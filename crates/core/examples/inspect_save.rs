// 存档勘察工具：打印版本信息、维度、区块状态分布、地表覆盖率与方块直方图。
//
// 用法：
//   cargo run -p mcworld-core --example probe_save -- <存档目录>
//   或设置环境变量 MCWORLD_TEST_SAVE。
//
// 这是适配新版本存档时的第一手证据来源，避免凭猜测改代码。
use mcworld_core::chunk::SliceMode;
use mcworld_core::world::{RegionKind, World};
use std::collections::BTreeMap;

fn main() {
    let path = std::env::args()
        .nth(1)
        .or_else(|| std::env::var("MCWORLD_TEST_SAVE").ok());
    let Some(path) = path else {
        println!("用法: probe_save <存档目录>");
        return;
    };
    let world = match World::open(&path) {
        Ok(w) => w,
        Err(e) => {
            println!("打开失败: {e}");
            std::process::exit(1);
        }
    };

    println!("版本        : {}", world.level.version_name());
    println!("DataVersion : {}", world.level.data_version());
    println!("世界名      : {}", world.level.level_name());
    println!("出生点      : {:?}", world.level.spawn());
    println!("种子        : {:?}", world.seed());
    println!("维度数      : {}", world.dimensions.len());

    for dim in &world.dimensions {
        println!("\n== 维度 {} ({}) ==", dim.display, dim.id);
        for kind in [RegionKind::Terrain, RegionKind::Entities, RegionKind::Poi] {
            println!("  {} 目录存在: {}", kind.label(), dim.exists(kind));
        }
        if !dim.exists(RegionKind::Terrain) {
            continue;
        }
        let chunks = world.scan_chunks(dim, &mut |_, _| {}).unwrap_or_default();
        println!("  区块总数: {}", chunks.len());
        if chunks.is_empty() {
            continue;
        }

        let mut status: BTreeMap<String, usize> = BTreeMap::new();
        for c in &chunks {
            *status.entry(c.status.clone()).or_default() += 1;
        }
        let mut status: Vec<_> = status.into_iter().collect();
        status.sort_by_key(|(_, n)| std::cmp::Reverse(*n));
        println!("  状态分布: {status:?}");

        let samples: Vec<_> = chunks
            .iter()
            .step_by((chunks.len() / 40).max(1))
            .take(40)
            .collect();
        let mut cache = mcworld_core::world::RegionCache::new(32);
        let mut covered = 0usize;
        let mut blocks: BTreeMap<String, u64> = BTreeMap::new();
        for c in &samples {
            if let Some(surf) = world.chunk_surface(dim, c.x, c.z, &mut cache, SliceMode::Surface) {
                let solid: Vec<_> = surf
                    .columns
                    .iter()
                    .filter(|col| col.block != "air")
                    .collect();
                if !solid.is_empty() {
                    covered += 1;
                }
                for col in solid {
                    *blocks.entry(col.block.clone()).or_default() += 1;
                }
            }
        }
        println!(
            "  地表覆盖率(抽样 {}): {:.1}%",
            samples.len(),
            covered as f64 / samples.len().max(1) as f64 * 100.0
        );
        let mut top: Vec<_> = blocks.into_iter().collect();
        top.sort_by_key(|(_, n)| std::cmp::Reverse(*n));
        top.truncate(8);
        println!("  抽样方块 Top8: {top:?}");
    }
}
