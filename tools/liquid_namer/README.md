# 液体锚点命名库 · 训练与迭代维护指南

本目录存放 **纯代码多锚点炼金命名系统** 的离线构建、全空间聚类采样与多轮收敛审计工具链。  
运行时由 Godot 内的 [liquid_namer.gd](../../scripts/systems/liquid_namer.gd) 直接读取 [data/liquid_archetypes.json](../../data/liquid_archetypes.json) 做 17 维混合距离最近邻匹配（零深度学习运行时依赖、`< 1.2 ms` 无缓存推理、支持缓存与多语言）。

> **设计原则**：不需要训练深度学习模型；离线通过 **全空间采样 + K-Means++ 聚类 + 大模型（教师）多轮边缘审校** 来收敛锚点库，运行时只做纯代码最近邻匹配。

---

## 一、文件清单

| 文件 | 作用 |
| :--- | :--- |
| `metric.py` | 定义与 Godot 端 `LiquidNamer` 严格一致的混合距离度量与位掩码最近邻分类器。 |
| `build_db.py` | 唯一数据源：维护全部 `archetypes`（`id`、中英真名、`tier`、`priority_bias`、多组 `anchors`），校验唯一性与现役配方 100% 精准命中后，输出 `data/liquid_archetypes.json`。 |
| `cluster_audit.py` | 在全空间生成 8,000 条测试向量（现役配方、稀释/蒸馏变体、2/3 料游戏内混配、1–6 性质全空间随机采样），执行 K-Means++ 聚类与边界歧义统计，输出审计 JSON。 |
| `audit_round1.json` / `audit_round2.json` / `audit_final.json` | 各轮收敛审计快照，便于追踪指标变化。 |

---

## 二、距离度量公式（Python 与 GDScript 必须保持逐位一致）

给定查询向量 $q$ 与锚点 $a$（所有维度钳制 $\ge 0$，`heal` 按 `SLIME_INITIAL_MASS = 100.0` 折算进 `heal_fraction`）：

$$\text{dist}(q, a) = w_{\text{mag}} \|q - a\|_2 + w_{\text{cos}} \left(1 - \frac{q \cdot a}{\|q\|_2 \|a\|_2}\right) + w_{\text{pres}} \cdot d_{\text{Jaccard}}(A_q, A_a) + w_{\text{tot}} \left|\sum q_i - \sum a_i\right| + \text{priority\_bias}$$

其中活跃性质集合 $A_x = \{i \mid x_i > \text{active\_threshold}\}$。默认超参存于 `data/liquid_archetypes.json` 的 `metric` 字段中：
- `magnitude_weight = 1.0`（区分浓度阶梯：稀释 / 常规 / 高浓 / 蒸馏超浓）
- `cosine_weight = 0.65`（区分性质配比方向）
- `presence_weight = 0.45`（防止缺关键性质或误带无关性质）
- `total_conc_weight = 0.35`（辅助区分总浓度量级）
- `active_threshold = 0.04`

---

## 三、标准 4 步收敛与重训练流程（新增性质 / 非线性效果时复用）

以后当你 **① 新增一种性质**、**② 新增一条性质间非线性作用（如燃烧+霜冻抵消、重力+收缩坍缩）**，或 **③ 新增一批游戏内基础液体配方** 时，按以下 4 步执行即可，**Godot 端 `liquid_namer.gd` 无需修改任何代码**：

### Step 1：同步基础定义
1. **如果新增了性质**：
   - 在 `build_db.py` 的 `PROPERTY_ORDER` 末尾追加新性质 ID（`liquid_namer.gd` 会动态读取 JSON 里的 `property_order`，自动兼容）。
   - 在 `scripts/ui/ui_panel_style.gd` 的 `PROPERTY_BAR_COLORS` 中补上该性质的专属配色。
   - 在 `cluster_audit.py` 的采样配置中确认新性质已纳入全空间采样（若是无上限浓缩通道，同步标注）。
2. **如果新增了现役液体配方**：
   - 在 `build_db.py` 的 `CANONICAL_RECIPES` 中补入该配方的精确 `effects` 与现役真名，作为第 1 轮种子锚点。

### Step 2：第 1~2 轮起锚与初版构建
1. 为新性质的单性质浓度阶梯（低 / 中 / 高 / 蒸馏超浓）以及关键双性质/非线性涌现组合补充锚点与科学炼金风格真名（`zh_CN` + `en`）。
2. 运行构建脚本并校验唯一性与配方命中率：
   ```bash
   python3 tools/liquid_namer/build_db.py
   ```
   确保输出：`100% unique id / zh_CN / en` 且 `canonical recipe exact match = 100% (dist = 0.0000)`。

### Step 3：第 3 轮全空间采样 + K-Means 聚类审计
运行全空间 8,000 点聚类与边界审计：
```bash
python3 tools/liquid_namer/cluster_audit.py
```
重点查看输出的审计报告（默认写入 `tools/liquid_namer/audit_round1.json`，可按轮次另存备份）：
1. **未覆盖远点聚类中心**（`far_clusters`，`dist > 0.72`）：这些是玩家通过混捣/蒸馏能调出来、但目前没有贴切锚点覆盖的盲区。
2. **边界歧义点**（`ambiguous_points`，`margin < 0.06`）：两个命名队伍抢同一个混合区域（常见于对称配方如 `伤害=燃烧` 与第三性质混配）。
3. **过宽/低区分度队伍**（`overbroad_archetypes`）：类内方差过大的兜底分类，报告里已自动附带 2-way K-Means 子聚类中心。

### Step 4：大模型（教师）边缘审校 → 循环至收敛
将上一步审计报告中的远点中心、边界歧义点和过宽队伍交给大模型（或派 subagent 充当教师）做如下决策并回写 `build_db.py`：
- **吸收归队（补多锚点）**：若该向量在语义上属于已有真名的自然变体（如轻度掺杂、稀释/蒸馏态），直接往对应条目里追加第 2/3/4 个锚点。
- **改队 / 消歧**：若某边界点归属不合理，在正确队伍侧补充锚点，或移除旧队伍中过宽的重叠锚点。
- **新开队伍（分裂）**：若某高密度远点聚落或过宽子聚类代表一个独立且有辨识度的非线性炼金现象，当场新造一个科学炼金真名（中英双语）加入数据库。

修改完成后重复执行 `build_db.py` → `cluster_audit.py`，通常 **2 轮审校**即可看到 `mean_nearest_dist`、`far_point_ratio` 与游戏内 `double_mix / triple_mix` 远点率明显收敛。

---

## 四、验收命令

每次更新完 `data/liquid_archetypes.json` 后，在项目根目录跑一遍 Godot 无头集成测试，确认 Python ⇄ Godot 命名与距离 100% 一致：

```bash
/Applications/Godot.app/Contents/MacOS/Godot --headless --path /Users/yksilvery/Godot/magic -s tests/test_liquid_namer_and_dynamic_bottles.gd
```

---

## 五、命名风格约定（科学炼金 · 务实派）

- **保留现役配方经典名**：与 `item_database.gd` 保持一致（如 `泡泡水`、`碎晶浆`、`魔能甘油`、`烈焰油`、`暗影蚀液` 等）。
- **务实科学炼金质感**：多用实验室/材料化学语感（如 `试剂`、`溶胶`、`乳液`、`悬浊液`、`冷媒`、`淬液`、`酸浆`、`蚀液`、`硝油`、`焦油`、`电解液`、`压载液`、`示踪液`、`覆膜液`、`合剂`、`浓缩液`、`漂洗液`），避免东方玄幻式浮夸词（如 `裂魂`、`崩星`、`不死`、`穹岳`、`狂涌`、`圣水` 等），也避免机械乐高式前缀拼接。
- **多语言同步**：每条真名同步维护 `zh_CN` 与 `en`，未来扩展 `ja` 等语言只需在 JSON 中追加对应键，无需改动任何算法或模型。
