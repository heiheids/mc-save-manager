//! 界面多语言（i18n）。
//!
//! 格式化宏 [	r!]：与 ormat! 用法相同，但把中文模板查表换成当前语言。
//! Rust 要求格式串是字面量，所以这里在运行时做占位符替换。
//!
//! 设计要点：
//! - **原文即键**：源码里写 `i18n::t("打开存档")`，键就是中文原文。
//!   这样中英两份语言文件天然对齐，缺失翻译时自动回退到中文原文，不会 panic。
//! - 语言文件放在可执行文件旁边的 `lang/` 目录，程序内置同样内容的兜底副本，
//!   文件丢失时仍可运行。
//! - 语言来源：`config.json` 的 `language` 字段（`auto` / `zh` / `en`）；
//!   `auto` 时按系统语言判定。手动切换会写回 `config.json`。
//! - `t()` 返回 `&'static str`，查表零拷贝，可以放心在每帧绘制的界面代码里调用。

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{OnceLock, RwLock};

/// 可选语言。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lang {
    Zh,
    En,
}

impl Lang {
    pub fn code(self) -> &'static str {
        match self {
            Lang::Zh => "zh",
            Lang::En => "en",
        }
    }

    /// 语言在菜单里的自称（不翻译，任何语言下都显示原文）。
    pub fn native_name(self) -> &'static str {
        match self {
            Lang::Zh => "简体中文",
            Lang::En => "English",
        }
    }
}

/// 内置兜底语言表：中文原文 → 英文译文。随二进制一起发布。
const EMBEDDED_EN: &str = include_str!("../../../lang/en-US.json");
/// 内置中文表：中文原文 → 自身（保证文件结构一致，也便于将来改写成正式键名）。
const EMBEDDED_ZH: &str = include_str!("../../../lang/zh-CN.json");

struct State {
    lang: Lang,
    /// 是否「跟随系统语言」。true 时 config.json 里写 auto。
    auto: bool,
    /// 当前生效的译文表；查不到时回退到键本身。
    table: HashMap<&'static str, &'static str>,
}

static STATE: OnceLock<RwLock<State>> = OnceLock::new();

fn state() -> &'static RwLock<State> {
    STATE.get_or_init(|| {
        let lang = read_config_language().unwrap_or_else(detect_system_language);
        RwLock::new(State {
            lang,
            auto: config_is_auto(),
            table: load_table(lang),
        })
    })
}

/// 程序启动时调用一次：读配置、载入语言文件、安装兜底默认值。
pub fn init() {
    let _ = state();
}

/// 当前语言。
pub fn current() -> Lang {
    state().read().map(|s| s.lang).unwrap_or(Lang::Zh)
}

/// 手动切换语言，并写回 `config.json`。
pub fn set_language(lang: Lang) {
    if let Ok(mut s) = state().write() {
        s.lang = lang;
        s.auto = false;
        s.table = load_table(lang);
    }
    write_config_language(Some(lang));
}

/// 是否处于「跟随系统语言」模式。
pub fn is_auto() -> bool {
    state().read().map(|s| s.auto).unwrap_or(true)
}

/// 切回「跟随系统语言」，并立即按系统语言重载界面。
pub fn set_auto() {
    let lang = detect_system_language();
    if let Ok(mut s) = state().write() {
        s.lang = lang;
        s.auto = true;
        s.table = load_table(lang);
    }
    write_config_language(None);
}

/// 翻译一段界面文字。`key` 是中文原文。
pub fn t(key: &'static str) -> &'static str {
    if let Ok(s) = state().read() {
        if let Some(v) = s.table.get(key) {
            return v;
        }
    }
    key
}

/// 解析 `:.N` 形式的精度说明，返回小数位数。
fn parse_precision(spec: &str) -> Option<usize> {
    let rest = spec.strip_prefix(":.")?;
    if rest.is_empty() || !rest.chars().all(|c| c.is_ascii_digit()) {
        return None;
    }
    rest.parse::<usize>().ok().map(|n| n.min(6))
}

/// 维度名等运行期字符串的翻译表。
///
/// 这些名字由内核按存档布局生成（主世界 / 下界 / 末地），不是编译期字面量，
/// 所以单独维护一张小表，避免把整个语言文件做成可变大小的静态数据。
fn dim_names(lang: Lang) -> &'static [(&'static str, &'static str)] {
    match lang {
        Lang::Zh => &[("主世界", "主世界"), ("下界", "下界"), ("末地", "末地")],
        Lang::En => &[
            ("主世界", "Overworld"),
            ("下界", "The Nether"),
            ("末地", "The End"),
        ],
    }
}

/// 翻译运行期生成的字符串（例如维度名）。
///
/// `t()` 的键要求 `&'static str`，而维度名是 `String`，所以这里按内容查表；
/// 查不到时原样返回。语言切换后结果随之变化。
pub fn tr_str(s: &str) -> String {
    if let Ok(state) = state().read() {
        if let Some((_, v)) = state.table.iter().find(|(k, _)| **k == s) {
            return (*v).to_string();
        }
        let lang = state.lang;
        if let Some((_, v)) = dim_names(lang).iter().find(|(k, _)| *k == s) {
            return (*v).to_string();
        }
    }
    s.to_string()
}

/// 翻译并注入占位符。模板里用 `{name}` 形式。
///
/// 例：`i18n::tf("正在保存 {n} 个区块…", &[("n", n.to_string())])`
pub fn tf(template: &'static str, args: &[(&str, String)]) -> String {
    let mut out = t(template).to_string();
    for (k, v) in args {
        out = out.replace(&format!("{{{k}}}"), v);
    }
    out
}

/// 翻译并按顺序填充 `{}`、`{:?}`、`{:.1}` 一类**位置式**占位符。
///
/// 参数已在调用点格式化好（Rust 的格式串必须是字面量，所以这里自己实现替换）。
/// 例：`i18n::tr_args("已删除 {} 个实体（{dim}）", &[&stats.removed, &stats.chunks_emptied])`
///
/// 命名占位符 `{name}` 会原样保留，需要先用 [`tf`] 填好或调用方自行替换。
pub fn tr_args(template: &'static str, args: &[&dyn std::fmt::Display]) -> String {
    let src = t(template);
    let mut out = String::with_capacity(src.len() + 16);
    let mut idx = 0usize;
    let mut chars = src.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '{' {
            let next = chars.peek().copied();
            match next {
                Some('{') => {
                    chars.next();
                    out.push('{');
                }
                _ => {
                    // 读到闭合的 '}'，忽略其中的格式说明（`:.1` / `:?` 等）
                    let mut spec = String::new();
                    for c2 in chars.by_ref() {
                        if c2 == '}' {
                            break;
                        }
                        spec.push(c2);
                    }
                    if spec.starts_with('{') {
                        out.push('{');
                        out.push_str(&spec);
                        out.push('}');
                        continue;
                    }
                    match args.get(idx) {
                        Some(v) => {
                            // 支持最常见的精度说明 `{:.1}` / `{:.2}`：
                            // 参数本身只能给 Display，所以在字符串层面做一次四舍五入。
                            let text = v.to_string();
                            match parse_precision(&spec) {
                                Some(prec) => match text.parse::<f64>() {
                                    Ok(num) => out.push_str(&format!("{num:.prec$}")),
                                    Err(_) => out.push_str(&text),
                                },
                                None => out.push_str(&text),
                            }
                            idx += 1;
                        }
                        None => {
                            out.push('{');
                            out.push_str(&spec);
                            out.push('}');
                        }
                    }
                }
            }
        } else if c == '}' {
            if chars.peek() == Some(&'}') {
                chars.next();
            }
            out.push('}');
        } else {
            out.push(c);
        }
    }
    out
}

/// 语言文件所在目录：可执行文件旁的 `lang/`；找不到时用源码目录（开发期）。
fn lang_dir() -> Option<PathBuf> {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let p = dir.join("lang");
            if p.is_dir() {
                return Some(p);
            }
        }
    }
    let src = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../lang");
    if src.is_dir() {
        return Some(src);
    }
    None
}

fn load_table(lang: Lang) -> HashMap<&'static str, &'static str> {
    let embedded = match lang {
        Lang::Zh => EMBEDDED_ZH,
        Lang::En => EMBEDDED_EN,
    };
    let raw = lang_dir()
        .map(|d| {
            d.join(format!(
                "{}.json",
                match lang {
                    Lang::Zh => "zh-CN",
                    Lang::En => "en-US",
                }
            ))
        })
        .and_then(|p| std::fs::read_to_string(p).ok())
        .unwrap_or_else(|| embedded.to_string());

    let map = parse_flat_json(&raw);
    if map.is_empty() {
        // 文件损坏时退回内置副本，保证界面不会变成一片键名。
        parse_flat_json(embedded)
    } else {
        map
    }
}

/// 解析扁平 `{"键": "值"}` JSON（只支持字符串值，够语言文件用）。
///
/// 为了不引入 serde，这里用最小解析器；输入是我们自己维护的语言文件。
fn parse_flat_json(raw: &str) -> HashMap<&'static str, &'static str> {
    let mut out = HashMap::new();
    let bytes = raw.as_bytes();
    let mut i = 0usize;
    while i < bytes.len() {
        let Some((key, next)) = read_json_string(raw, i) else {
            i += 1;
            continue;
        };
        let mut j = next;
        while j < bytes.len() && (bytes[j] as char).is_whitespace() {
            j += 1;
        }
        if j < bytes.len() && bytes[j] == b':' {
            j += 1;
            while j < bytes.len() && (bytes[j] as char).is_whitespace() {
                j += 1;
            }
            if let Some((val, after)) = read_json_string(raw, j) {
                let k: &'static str = Box::leak(key.into_boxed_str());
                let v: &'static str = Box::leak(val.into_boxed_str());
                out.insert(k, v);
                i = after;
                continue;
            }
        }
        i = next;
    }
    out
}

fn read_json_string(s: &str, start: usize) -> Option<(String, usize)> {
    let bytes = s.as_bytes();
    let mut i = start;
    while i < bytes.len() && bytes[i] != b'"' {
        i += 1;
    }
    if i >= bytes.len() {
        return None;
    }
    i += 1;
    let mut buf = String::new();
    let mut escaped = false;
    while i < bytes.len() {
        let c = bytes[i];
        if escaped {
            match c {
                b'n' => buf.push('\n'),
                b't' => buf.push('\t'),
                b'r' => buf.push('\r'),
                b'"' => buf.push('"'),
                b'\\' => buf.push('\\'),
                b'u' => {
                    // \uXXXX（语言文件里极少见，做最小支持）
                    if i + 4 < bytes.len() {
                        let hex = &s[i + 1..i + 5];
                        if let Ok(code) = u32::from_str_radix(hex, 16) {
                            if let Some(ch) = char::from_u32(code) {
                                buf.push(ch);
                            }
                        }
                        i += 5;
                        escaped = false;
                        continue;
                    }
                }
                _ => buf.push(c as char),
            }
            escaped = false;
            i += 1;
            continue;
        }
        match c {
            b'\\' => escaped = true,
            b'"' => return Some((buf, i + 1)),
            _ => {
                // 逐字节拼接会破坏 UTF-8，这里按字符推进。
                let ch = s[i..].chars().next()?;
                buf.push(ch);
                i += ch.len_utf8();
                continue;
            }
        }
        i += 1;
    }
    None
}

// ---------------------------------------------------------------------------
// 配置与系统语言
// ---------------------------------------------------------------------------

/// `config.json` 的位置：可执行文件目录；开发期退回工程根目录。
fn config_path() -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            return dir.join("config.json");
        }
    }
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../config.json")
}

/// 读取配置里 `language` 字段，`auto` 或缺失返回 `None`。
fn read_config_language() -> Option<Lang> {
    let raw = std::fs::read_to_string(config_path()).ok()?;
    let lower = raw.to_ascii_lowercase();
    let idx = lower.find("\"language\"")?;
    let rest = &raw[idx..];
    let colon = rest.find(':')?;
    let rest = &rest[colon + 1..];
    let start = rest.find('"')? + 1;
    let end = rest[start..].find('"')? + start;
    match rest[start..end].trim().to_ascii_lowercase().as_str() {
        "zh" | "zh-cn" | "zh_cn" | "chinese" | "中文" => Some(Lang::Zh),
        "en" | "en-us" | "en_us" | "english" => Some(Lang::En),
        _ => None,
    }
}

fn write_config_language(lang: Option<Lang>) {
    let value = match lang {
        Some(l) => l.code(),
        None => "auto",
    };
    let body = format!("{{\n  \"language\": \"{value}\"\n}}\n");
    let _ = std::fs::write(config_path(), body);
}

/// 配置文件里是否显式写了 `auto`（或没有该字段）。
fn config_is_auto() -> bool {
    read_config_language().is_none()
}

/// 系统语言判定。优先显式环境变量，其次 Windows UI 语言，最后 `LANG`。
fn detect_system_language() -> Lang {
    if let Ok(v) = std::env::var("MCSM_LANG") {
        match v.trim().to_ascii_lowercase().as_str() {
            "zh" | "zh-cn" | "zh_cn" => return Lang::Zh,
            "en" | "en-us" | "en_us" => return Lang::En,
            _ => {}
        }
    }

    #[cfg(windows)]
    {
        // 直接调 kernel32，不引入 windows-sys 依赖。
        // 主语言 ID（低 10 位）为 0x04 表示中文。
        extern "system" {
            fn GetUserDefaultUILanguage() -> u16;
        }
        // SAFETY: 该 Win32 函数无参数、无副作用，任何线程调用都安全。
        let lang_id = unsafe { GetUserDefaultUILanguage() };
        return if lang_id & 0x3ff == 0x04 {
            Lang::Zh
        } else {
            Lang::En
        };
    }

    #[cfg(not(windows))]
    {
        for key in ["LC_ALL", "LC_MESSAGES", "LANG"] {
            if let Ok(v) = std::env::var(key) {
                let v = v.to_ascii_lowercase();
                if v.starts_with("zh") {
                    return Lang::Zh;
                }
                if v.starts_with("en") {
                    return Lang::En;
                }
            }
        }
        Lang::En
    }
}

/// 与 `format!` 用法一致，但会先按当前语言翻译模板。
///
/// 例：`tr!("已删除 {} 个块", n)`、`tr!("用时 {:.2}s", secs)`
///
/// 说明：命名占位符 `{name}` 无法通过宏传值，需改用 [`tf`]。
#[macro_export]
macro_rules! tr {
    ($fmt:literal $(, $arg:expr)* $(,)?) => {
        $crate::i18n::tr_args($fmt, &[$(&$arg as &dyn ::std::fmt::Display),*])
    };
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_flat_json() {
        let m = parse_flat_json("{\n \"打开存档\": \"Open save\",\n \"保存\": \"Save\"\n}");
        assert_eq!(m.get("打开存档"), Some(&"Open save"));
        assert_eq!(m.get("保存"), Some(&"Save"));
    }

    #[test]
    fn tr_args_replaces_placeholders_in_order() {
        init();
        let out = tr_args("A {} B {}", &[&1, &"two"]);
        assert!(out.contains("A 1 B two"), "实际输出: {out}");
    }

    #[test]
    fn tr_args_honours_precision_spec() {
        init();
        let out = tr_args("用时 {:.2}s", &[&1.23456_f64]);
        assert!(out.contains("1.23"), "实际输出: {out}");
    }

    #[test]
    fn tr_args_keeps_braces_when_args_run_out() {
        init();
        let out = tr_args("只有 {} 个", &[]);
        assert_eq!(out, "只有 {} 个");
    }

    #[test]
    fn missing_key_falls_back_to_key() {
        init();
        assert_eq!(t("__不存在的键__"), "__不存在的键__");
    }

    #[test]
    fn embedded_tables_are_non_empty() {
        assert!(!parse_flat_json(EMBEDDED_ZH).is_empty());
        assert!(!parse_flat_json(EMBEDDED_EN).is_empty());
    }
}
