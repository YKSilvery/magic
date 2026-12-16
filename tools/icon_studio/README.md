# Pixel Icon Studio（32×32 像素图标工坊）

基于开源 React 像素画布引擎 [dotting](https://github.com/hunkim98/dotting) 与零依赖 Python 3 本地后端构建，支持 **macOS / Windows / Linux** 跨平台直接运行。

## 启动方式

- **Windows**：双击 `tools/icon_studio/start_windows.bat`（仅需安装 Python 3，无需 Node.js）
- **macOS / Linux**：运行 `bash tools/icon_studio/start_mac_linux.sh` 或 `python3 tools/icon_studio/server.py`

启动后会自动打开 `http://127.0.0.1:4173`。

## 图标管线与目录说明

1. **AI 原版烘焙目录**：`assets/ui/icons/ai/<id>.png`
   - 由 `tools/pixel_icons/build.gd` 将 `tools/pixel_icons/pixel_icons.svg` 中的每个 `<g id="...">` 烘焙为 32×32 PNG，并包含默认 32×32 鼠标指针（`cursor_arrow`、`cursor_hand`）。
   - 后续新增 AI 图标流程：先在 `pixel_icons.svg` 写入 SVG，再运行 `Godot --headless --script res://tools/pixel_icons/build.gd` 烘焙为 `ai/<id>.png` 并重新打包。
2. **人工精修目录**：`assets/ui/icons/human/<id>.png`
   - 在网页工坊点击「保存为人工版」后写入此目录，打包时自动覆盖同 ID 的 AI 原版。
   - 编辑器内可按「AI 原版 / 人工已改 / 待补绘」筛选，并自动扫描 `scripts/data/item_database.gd` 中尚未绘制的新物品。
   - 编辑时底层默认叠加半透明 AI 原版参考图层，**仅作描摹参考，保存和导出时不会写入最终 PNG**。
3. **元数据与光标热点**：`assets/ui/icons/meta.json`
   - 保存鼠标光标热点坐标（`cursors.<id>.{x, y}`）以及自定义图标的中文备注、分类。
4. **游戏运行时图集**：`assets/ui/pixel_icons.png` + `assets/ui/pixel_icons.tres`
   - 每次在网页中保存、新建或还原图标，后端会自动重新打包图集并更新 `.tres`，无需重新打开命令行。

## 修改前端代码（可选）

已预编译好的静态页面位于 `tools/icon_studio/dist/`，迁移到其他电脑无需安装 Node.js。
如需二次开发前端：

```bash
cd tools/icon_studio/web
npm install
npm run build
```
