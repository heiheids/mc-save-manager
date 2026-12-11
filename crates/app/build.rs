// 构建脚本：把预生成的资源对象（图标 / 版本信息 / 清单）链接进 exe。
//
// 背景：eframe 程序本身不会带图标和版本信息，Windows 资源必须靠链接一个
// 含 `.rsrc` 节的 COFF 对象来注入。之前这一步写在机主本地的
// `.cargo/config.local.toml` 里（该文件不进版本库），所以换台机器或用
// 普通 `cargo build` 构建出来的 exe 就没有图标、没有版本信息。
//
// 现在改由构建脚本声明链接参数：路径用 CARGO_MANIFEST_DIR 推导，
// 不含绝对路径，仓库内任何环境都能复现。
//
// 资源对象由 `.ci/make_rsrc_obj.js` 从 `assets/icon.ico` + 根 Cargo.toml
// 的版本号生成；打包脚本会在构建前自动重生成，避免版本号过期。

fn main() {
    println!("cargo:rerun-if-changed=assets/icon_obj.obj");
    println!("cargo:rerun-if-changed=assets/icon.ico");

    // 只有 Windows 目标才有资源节概念；其它平台直接跳过。
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }

    let manifest_dir = match std::env::var("CARGO_MANIFEST_DIR") {
        Ok(v) => std::path::PathBuf::from(v),
        Err(_) => return,
    };
    let obj = manifest_dir.join("assets").join("icon_obj.obj");

    if obj.exists() {
        println!("cargo:rustc-link-arg={}", obj.display());
    } else {
        // 缺对象不阻断构建，但明确警告：产物会没有图标/版本信息。
        println!(
            "cargo:warning=缺少资源对象 {}，构建出的 exe 将没有图标与版本信息",
            obj.display()
        );
    }
}
