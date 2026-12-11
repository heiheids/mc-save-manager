// 配色覆盖率检查：扫描存档中出现的所有方块名，报告缺失配色的方块。
//
// 用法：
//   cargo run -p mcworld-core --example check_colors -- <存档目录> [维度id]
//
// 缺失配色会在地图上显示为灰块，因此新版本适配时必须确保覆盖率为 100%。
use mcworld_core::chunk::{self, SliceMode};
use mcworld_core::colors;
use mcworld_core::world::{RegionCache, RegionKind, World};
use std::collections::BTreeMap;

fn main() {
    let mut args = std::env::args().skip(1);
    let Some(path) = args
        .next()
        .or_else(|| std::env::var("MCWORLD_TEST_SAVE").ok())
    else {
        println!("用法: check_colors <存档目录> [维度id]");
        return;
    };
    let only = args.next();
    let world = match World::open(&path) {
        Ok(w) => w,
        Err(e) => {
            println!("打开失败: {e}");
            std::process::exit(1);
        }
    };

    for dim in &world.dimensions {
        if let Some(want) = &only {
            if &dim.id != want {
                continue;
            }
        }
        if !dim.exists(RegionKind::Terrain) {
            continue;
        }
        let chunks = world.scan_chunks(dim, &mut |_, _| {}).unwrap_or_default();
        let mut cache = RegionCache::new(64);
        let mut seen: BTreeMap<String, u64> = BTreeMap::new();
        let mut missing: BTreeMap<String, u64> = BTreeMap::new();
        let mut full = 0usize;
        for c in chunks.iter().filter(|c| c.status.ends_with("full")) {
            let Some(tag) = cache.get(dim, c.x, c.z) else {
                continue;
            };
            full += 1;
            for s in chunk::parse_sections(&tag) {
                for name in &s.palette {
                    if colors::is_air_like(name) {
                        continue;
                    }
                    *seen.entry(name.clone()).or_default() += 1;
                    if !colors::is_known(name) {
                        *missing.entry(name.clone()).or_default() += 1;
                    }
                }
            }
        }
        let total = seen.values().sum::<u64>().max(1);
        let miss = missing.values().sum::<u64>();
        println!(
            "{}: 完整区块 {full}，调色板方块 {} 种，缺失配色 {} 种 / {} 次（{:.3}%）",
            dim.display,
            seen.len(),
            missing.len(),
            miss,
            miss as f64 / total as f64 * 100.0
        );
        let mut top: Vec<_> = missing.into_iter().collect();
        top.sort_by_key(|(_, n)| std::cmp::Reverse(*n));
        for (name, n) in top.iter() {
            println!("    缺失 {name} x{n}");
        }
    }
}
