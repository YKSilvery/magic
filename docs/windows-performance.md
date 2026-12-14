# Windows 开发与性能记录

2026-12-14，分支 `feature/layer-one-elites`，基于 `aedaea8` 的本地改动。历史数据只用于定位回退。

## 运行与验证

在仓库根目录执行。以下 PowerShell 示例使用本机 Steam Godot 4.8，其他机器替换为实际路径。README 提到的 4.7.2 是此前发布版使用的引擎。首次克隆先导入资源。整局测试用独立副本或隔离 user://，避免改动玩家存档。

```powershell
$godot = 'C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
& $godot --headless --import | Out-Host
& $godot --headless --check-only -s scripts/main/game_root.gd | Out-Host
& $godot --headless --fixed-fps 60 -s tests/test_treasure_chest.gd | Out-Host
& $godot --windowed --resolution 960x540 -s tests/test_runtime_pipeline_warmup.gd | Out-Host
```

- 管线测试必须开图形窗口并使用 Forward+。headless 会跳过，不能据此判断首帧表现。4.7.2 与 4.8 均通过 7 项预热检查。
- 逻辑测试按改动选 `tests/test_*.gd`。精英怪看 `test_giant_beetle`、`test_tiger_beetle`、`test_giant_spore_flower_and_l1_loot`。物理看 `test_loose_item_collision`、`test_item_water`。地图看 `test_portal_chart`。综合入口 `tests/run_mvp_tests.gd`。
- 上轮在原提交也复现了三项失败：`test_actor_status_effects` 读取缺失的 damage_strength，`test_item_water` 空瓶与满瓶浮沉断言，`test_shared_harvest` 客户端同步及奖励。逐条对比，其他断言失败仍可能是新回归。退出时另有纹理 RID 泄漏日志。未做完整多人或大规模战斗压测。

## 哪些改动容易退化

- 约 4.57 万节点的第一层场景中，404 个掉落物曾无法休眠。干地交给 Jolt 默认积分，近水保留原来的重力、浮力、阻尼顺序。全局改成默认积分会破坏水果和木材浮力。
- 镜头外休眠敌人在感知检查之间合并部分单机更新。离线也可能有 OfflineMultiplayerPeer。相机查询需回退到 impact_camera 组，直接查世界节点所属视口可能得到 null。
- 渲染实例缓冲区已从 262144 增至 524288。预热时在真实世界里渲染临时样例，等两次 frame_post_draw 再释放。实验室提前预热 Ctrl，正式进世界时统一预热采集、轮廓、宝箱、拾取标记、路灯。新增特效复用正式材质、网格、MultiMesh 参数，避免触发真实奖励或联机事件。
- Ctrl 路径为 GameRoot._process → visual/loot_beacon_controller，按视野筛选，最多缓存 48 组箭头和阴影。点灯看 world/waystone_lantern、visual/lantern_guide_stream 和 GameRoot.on_waystone_lantern_lit_synced。ui/exploration_map 按约 1.2 ms 每帧分批填色，传送目的地资格立即生效。

## 历史实测

RTX 4060 Laptop，2560×1600，D3D12，Godot 4.7.2 Windows Release，关闭垂直同步。两轮独立对照，不能把调试版和发布版混在一起比较。

1. 基础优化前后。第一层种子 12345，加载后预热 3 秒，原地和移动各测 10 秒。由出生点调用 player.command_move_to(Vector3(0, 0, 17))。按实际帧间隔统计。

| 场景 | 平均 FPS 前 → 后 | P99 帧耗时前 → 后 |
| --- | --- | --- |
| 出生点 | 12.26 → 66.59 | 167.92 → 32.83 ms |
| 移动 | 14.84 → 76.59 | 124.22 → 23.86 ms |

2. 交互预热前后。同种子，移到第一盏灯旁，模拟 Ctrl 按键并调用点灯交互入口。首次 Ctrl 帧耗时 112.0 → 32.3 ms，首次点灯 54.3 → 30.1 ms。新增 Surface / Draw 管线分别由 2 / 0、1 / 0 降到 0 / 0。点灯前后已探索像素 1390 → 3481，队列清空。单次帧耗时受机器负载影响，回归优先确认新增编译数与实际交互行为。
