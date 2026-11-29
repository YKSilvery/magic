# 物品性质与交互 V1

本文保留 V1 的接口设计与当时的验收记录。现行物品、数值及操作见[现行 Wiki](wiki/README.md)。粗制斧头、资源节点、凝胶和轻跃药水复用同一套作用解析。背包和地面物品继续使用原来的实例及小数份数。

## 从定义到一次交互

| 层次 | 登记或保存的位置 | 本版行为 |
| --- | --- | --- |
| Actions | `ItemDefinition.actions` | 粗制斧头提供 `cut: 20`。普通资源采集使用 `impact`，持有无冲击属性的工具时沿用基础 20 点。 |
| Effects | `ItemDefinition.effects` | 每份物质提供数值效果。凝胶恢复 12 kg，精炼药剂恢复 35 kg。轻跃苔和轻跃药水分别按每份 12.5% 和 50% 增加敏捷。 |
| Responses | 目标的 `get_interaction_responses(context)` | 目标按照当前条件给出通道倍率。树木接受切割，树干落地后接受切割，岩石对切割免疫。Slime 接受恢复、敏捷、潮湿、冲击和环境直接伤害，巡逻者也接受敏捷和潮湿。 |
| States | `ItemInstance.states`、`ActorStatusEffects` | 按实例保存强度和剩余时间。装备状态可以缩放动作强度。角色的同名状态叠加强度，默认上限为 100%。敏捷从满强度开始 300 秒线性归零。接触水时潮湿维持满强度，离水后 20 秒线性归零。 |

一次接触在 `InteractionResolver` 内合并装备动作、实例状态与实际释放的剂量，乘目标响应倍率，然后调用目标的 `apply_interaction(properties, context)` 一次。目标自行扣血、倒伏、掉落或触发生命变化信号。判定响应的方法应只读。完全免疫的接触不会消耗涂层。坠落和倒木走冲击通道，危险区域保留原有的直接伤害、来源与触发间隔。

## 如何登记性质

在 `scripts/data/item_database.gd` 的物品记录中填写已支持的通道即可。以下是正式数据的摘录。

```gdscript
# 粗制斧头
"actions": {"cut": 20.0}

# 凝胶，每份恢复 12 kg
"effects": {"heal_fraction": 0.12}

# 轻跃药水，一整份增加 50% 敏捷
"effects": {"agility": 0.50}
```

新材料复用同一性质时，只需登记数值。真正的新行为需要让相应目标声明通道并实现该行为。装备状态可以采用 `{"strength": 0.5, "remaining": 2.0, "action_multipliers": {"cut": 2.0}}`，这会令切割在两秒内变为原来的 1.5 倍。

## 混合、转移与规则

`contents` 仍是「物质 ID → 份数」。`Mixture.sample` 预览指定份数，`take` 移出样本，`transfer` 按接收方剩余容量转移。在背包或研钵分装时可指定总份数，未接收的部分留在原容器。物品定义标记 `is_liquid` 后，液体须随容器携带。捣药产出按可容纳的量消耗原料与工具耐久。精炼时与凝胶一起取出的其他成分会进入精炼产物，整批装不下时保留原料与燃料。

木碗、加固木碗和晶石药瓶沿用内部通道 `contents`。晶石研钵的 8 份加工空间随工具实例保存。装备可在定义中显式声明 `channel_capacities`，例如测试夹具的 `{"coating": 1.0}`。使用 `source.transfer_to(tool, 0.25, "contents", "coating")` 进行转移，命中时由 `InteractionResolver.use_item(target, tool, 0.1, "coating")` 释放。正式斧头沿用原来的能力。

没有匹配规则时，各成分独立生效。喝下一份含 0.75 份凝胶和 0.25 份轻跃药水的混合物，会恢复最多 9 kg，同时增加 12.5% 敏捷。若原本没有敏捷，初始移动和水平跳跃倍率为 1.075，竖直跳跃倍率为 1.0375，三者在 37.5 秒内线性恢复。

自然规则登记在 `ItemDatabase` 的混合规则表。正式规则表目前为空。下面两条为独立的测试数据写法。

```gdscript
# 按浓度增效或抑制。附加的伤害按样本实际配对的份数结算，成分不变。
{"id": "test_pair", "priority": 10,
 "requires": {"A": 1.0, "B": 1.0},
 "multipliers": {"heal_fraction": 1.5, "agility": 0.5},
 "add_effects": {"damage_strength": 0.02}}

# 达到催化剂阈值后按限制原料量生成中和产物。催化剂可复用。
{"id": "test_neutralize", "priority": 20,
 "inputs": {"acid": 1.0, "base": 1.0},
 "outputs": {"neutral": 1.0}, "catalysts": {"catalyst": 0.1}}
```

物质反应在入容器时执行，效果修正在释放样本时执行。每个阶段先按优先级降序，再按唯一规则 ID 升序，每条规则在一次操作中只执行一次。后面的物质反应可使用前面刚生成的产物。规则校验输入与产出质量，允许反应改变总份数。上例若酸和碱的单位质量均为 1，产物单位质量应为 2。解锁配方由原有 `RecipeUnlockManager` 独立处理。

## 修改文件

下列路径相对于 `magic/`。新增脚本均有 Godot 生成的对应 `.gd.uid`。

| 位置 | 文件 |
| --- | --- |
| 静态定义、实例和混合运算 | `scripts/data/item_definition.gd`、`item_database.gd`、`item_instance.gd`、`mixture.gd`（新增） |
| 交互分发 | `scripts/interaction/interaction_resolver.gd`（新增）、`interaction_controller.gd` |
| 玩家与库存 | `scripts/player/inventory.gd`、`player_controller.gd`、`slime_stats.gd` |
| 目标与物理物品 | `scripts/world/harvestable_prop.gd`、`fallen_tree_log.gd`、`resource_node.gd`、`hazard_zone.gd`、`physical_item.gd` |
| 小游戏与界面 | `scripts/ui/brewing_minigame.gd`、`crafting_minigame.gd`、`inventory_ui.gd`、`inventory_grid_widget.gd`、`core_ui.gd` |
| 游戏循环 | `scripts/main/game_root.gd` |
| 测试 | `tests/run_mvp_tests.gd`，新增 `test_property_interactions.gd`、`test_property_actions.gd`、`test_item_transfers.gd`、`test_mixture_rules.gd` |
| 说明 | `docs/item-properties-v1.md` |

## 验证结果

Godot 4.7.2 本机运行了 10 组相关测试，共 356 项断言通过。四组新增测试分别为性质及配方集成 37 项、机械交互 13 项、物质转移 39 项、混合规则 45 项。六组已有测试共 222 项通过。Metal Forward+ 另跑了同一组 37 项集成断言，并从主场景的背包使用入口验证了食用、混饮及 HUD 反馈。

覆盖全部 16 个物品、全部 6 张锻造配方、3 张捣药配方及 1 张精炼配方，以及未知配方、知识解锁、装瓶、饮用、满容拒绝、精炼回滚、换手、拆堆和物理掉落。临时规则验证了共存、增效、抑制、中和、催化复用、生成产物与副作用。配方测试经过小游戏实际的开工、敲击或捣药、结算入口。主场景原本没有可点击的炼药台或独立卷轴物品，分别通过现有炼药台面板与配方知识接口验收。

同一地图种子 779340，逐种加入 16 个物品，60 Hz 固定模拟步长，本机无渲染主场景交替运行新旧版各四次。每次预热 120 帧，再取 7 组、每组 120 帧耗时的中位数。重构前为 **0.295 ms/帧**，重构后为 **0.300 ms/帧**。这项测量覆盖当前规模的主循环，未测低端设备或 GPU 极限帧率。

旧 MVP 的三条采集断言原先与实际掉落时机及专门的采集测试冲突。此次按已有行为校正为前两击只扣资源节点生命值，最后一击集中掉落。`test_polish_four_fixes` 的 26 项均通过，该旧测试仍在退出时报 3 个资源未释放。重构前基线同样出现。

可在项目根目录运行单组回归，例如 `godot --headless --fixed-fps 60 --path . --script res://tests/test_property_interactions.gd`。

## 本版边界

涂层储存和按剂量释放已通过测试，正式装备尚未配置涂层。火焰、寒霜、黏附、腐蚀持续状态及新的装备/材料留给后续具体玩法。现有腐蚀孢子区继续造成原有的定期直接伤害。药物反应按接触和释放结算，没有连续化学模拟。
