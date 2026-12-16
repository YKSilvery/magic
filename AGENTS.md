# Magic 快速接手

先看 `git status -sb` 和 `git log -1 --oneline`。下面是 2026-12-14 的快照，实时状态以工作区为准。按任务搜函数名，避免通读大型脚本。

## 核心设计原则：万物实体化

**让玩法从实体之间的物理关系中自然涌现。** 设计或修改交互时，先问：哪些实体发生了接触？它们各自的性质、状态和物理条件会产生什么结果？优先复用已有操作和通用规则，缺少规则时先考虑如何让同类实体共享。

- 尊重玩家操作和实际结果。点哪里就向哪里走，抛出的物品按实际落点结算。不要为了保证成功而自动吸附、修正落点，或给单个场景添加专属键位和操作提示。
- 例如，泉池就是盛着不同液体的池塘。容器入水后，能装多少取决于剩余容量和液体余量，取到的液体与原液混合。满瓶自然不会进液，无需为它单写例外。

## 当前进度

- Godot 3D 像素风采集生存游戏。史莱姆在空间褪色前采集、炼金、战斗，装载飞船并跃迁。第 1 层用菌林 A，第 2 层起复用晶原遗迹 B 并改层号。
- 分支 `feature/layer-one-elites`，本轮改动基于 `aedaea8`。已有首胜解锁、虎甲虫、巨型火焰花、重型独角仙、专属掉落及连发腔、增压腔。
- 本轮包含 Windows 性能优化、Ctrl 与点灯预热。祭坛模块兑换、群岛路灯、敌人行为和工作台界面的回归用例见 `tests/`。
- 本机源码 `E:\Codes\magic`，独立发布版 `E:\Codes\magic-win64\magic.exe`。改源码后用 F5 验证，发布版需重新导出。当前 project.godot 标记 4.8，已测发布版 4.7.2，Forward+ / D3D12 / Jolt。

## 入口和定位

`project.godot` → `scenes/main.tscn` → `scripts/main/game_root.gd`。GameRoot 组装节点和信号。图形启动先进入准备实验室，headless 自动开局。搜 `_start_new_run_async`、`load_saved_game_async`、`warp_to_layer_async` 追三条路径。

下表路径相对 `scripts/`，省略 .gd。

| 要改什么 | 先看哪里 |
| --- | --- |
| 生成、种子、刷怪 | GameRoot.build_world_definition_for_layer → data/world_definition → world/world_controller._generate_async → world/biome_world_generator |
| 操作、采集、战斗 | GameRoot._handle_world_left_click → player/player_controller → interaction/interaction_controller、interaction_resolver。状态在 core/actor_status_effects |
| 物品、炼金、法杖 | data/item_database 注册定义和配方，item_instance 存实例，mixture 管混合。背包在 player/inventory，落地在 world/physical_item。法杖看 systems/wand_* 和 world/wand_* |
| 敌人、首胜 | world/ 下 giant_flame_flower 继承 giant_spore_flower，rhino_beetle 继承 giant_beetle。联查 data/hunt_loot、core/recipe_unlock_manager、data/item_database |
| 时间、基地、跃迁 | core/ 下 simulation_clock、collapse_controller、cargo_tracker、warp_controller，基地在 world/persistent_base |
| 联机、存档 | net/coop_session 挂载 shared_items、shared_harvest、shared_enemies、shared_base、shared_fixtures。新增持久状态同时检查主机同步与 persistence/save_manager.capture_state，存档在 user://saves |
| 渲染、交互卡顿 | 世界节点在 WorldContainer，相机在 WorldViewport。视野判断复用 visual/actor_status_visuals.outside_view。首次出现的材质与网格组合接入 visual/runtime_pipeline_warmup.prepare，参考宝箱和路灯 |

玩法、物品 ID 和开发者命令按需查 [Wiki](docs/wiki/README.md)。[运行、性能基线和已知失败](docs/windows-performance.md) 只在调试或验收时读。
