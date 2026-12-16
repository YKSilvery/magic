import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Dotting, BrushTool, useBrush, useDotting, useHandlers } from "dotting";

const SIZE = 32;
const REF_LAYER_ID = "ai_ref";
const EDIT_LAYER_ID = "human_edit";

const TOOLS = [
  { id: BrushTool.DOT, label: "画笔", key: "B" },
  { id: BrushTool.ERASER, label: "橡皮", key: "E" },
  { id: BrushTool.PAINT_BUCKET, label: "油漆桶", key: "G" },
  { id: BrushTool.LINE, label: "直线", key: "L" },
  { id: BrushTool.RECTANGLE, label: "矩形", key: "R" },
  { id: BrushTool.RECTANGLE_FILLED, label: "实心矩", key: "Shift+R" },
  { id: BrushTool.ELLIPSE, label: "椭圆", key: "O" },
  { id: BrushTool.ELLIPSE_FILLED, label: "实心圆", key: "Shift+O" },
  { id: BrushTool.SELECT, label: "选区", key: "S" },
  { id: BrushTool.NONE, label: "抓手", key: "H" },
];

function emptyGrid() {
  return Array.from({ length: SIZE }, () => Array(SIZE).fill(""));
}

function hexToRgba(hex, alphaOverride = null) {
  if (!hex || typeof hex !== "string") return "";
  const h = hex.trim();
  if (!h) return "";
  if (h.startsWith("#")) {
    const raw = h.slice(1);
    if (raw.length === 6) {
      const r = parseInt(raw.slice(0, 2), 16);
      const g = parseInt(raw.slice(2, 4), 16);
      const b = parseInt(raw.slice(4, 6), 16);
      const a = alphaOverride !== null ? alphaOverride : 1;
      return `rgba(${r}, ${g}, ${b}, ${a})`;
    }
    if (raw.length === 8) {
      const r = parseInt(raw.slice(0, 2), 16);
      const g = parseInt(raw.slice(2, 4), 16);
      const b = parseInt(raw.slice(4, 6), 16);
      const a0 = parseInt(raw.slice(6, 8), 16) / 255;
      const a = alphaOverride !== null ? a0 * alphaOverride : a0;
      return `rgba(${r}, ${g}, ${b}, ${a.toFixed(3)})`;
    }
  }
  return h;
}

function gridToDottingArray(grid, alphaOverride = null) {
  const out = [];
  for (let r = 0; r < SIZE; r++) {
    const row = [];
    for (let c = 0; c < SIZE; c++) {
      const col = grid?.[r]?.[c] || "";
      row.push({
        rowIndex: r,
        columnIndex: c,
        color: col ? (alphaOverride !== null ? hexToRgba(col, alphaOverride) : col) : "",
      });
    }
    out.push(row);
  }
  return out;
}

function dottingLayerToGrid(layerData) {
  const grid = emptyGrid();
  if (!layerData) return grid;
  if (layerData instanceof Map) {
    layerData.forEach((rowMap, r) => {
      if (r < 0 || r >= SIZE || !(rowMap instanceof Map)) return;
      rowMap.forEach((cell, c) => {
        if (c < 0 || c >= SIZE) return;
        grid[r][c] = cell?.color || "";
      });
    });
    return grid;
  }
  if (Array.isArray(layerData)) {
    for (const row of layerData) {
      if (!Array.isArray(row)) continue;
      for (const cell of row) {
        if (!cell) continue;
        const { rowIndex: r, columnIndex: c, color } = cell;
        if (r >= 0 && r < SIZE && c >= 0 && c < SIZE) {
          grid[r][c] = color || "";
        }
      }
    }
  }
  return grid;
}

function extractPalette(grid) {
  const seen = new Set();
  const colors = [];
  if (!grid) return colors;
  for (let r = 0; r < SIZE; r++) {
    for (let c = 0; c < SIZE; c++) {
      const col = grid[r]?.[c];
      if (col && col.startsWith("#") && col.length === 7 && !seen.has(col.toLowerCase())) {
        seen.add(col.toLowerCase());
        colors.push(col.toLowerCase());
      }
    }
  }
  return colors.slice(0, 20);
}

function drawGridToCanvas(canvas, grid, scale = 1, hotspot = null) {
  if (!canvas) return;
  canvas.width = SIZE * scale;
  canvas.height = SIZE * scale;
  const ctx = canvas.getContext("2d");
  ctx.imageSmoothingEnabled = false;
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  if (grid) {
    for (let r = 0; r < SIZE; r++) {
      for (let c = 0; c < SIZE; c++) {
        const col = grid[r]?.[c];
        if (!col) continue;
        ctx.fillStyle = col;
        ctx.fillRect(c * scale, r * scale, scale, scale);
      }
    }
  }
  if (hotspot && scale >= 2) {
    ctx.strokeStyle = "#ff5544";
    ctx.lineWidth = 1;
    ctx.strokeRect(hotspot.x * scale + 0.5, hotspot.y * scale + 0.5, scale - 1, scale - 1);
  }
}

function gridToCursorDataUrl(grid) {
  const c = document.createElement("canvas");
  drawGridToCanvas(c, grid, 1, null);
  return c.toDataURL("image/png");
}

function PixelPreview({ grid, scale, bgClass, label, hotspot }) {
  const ref = useRef(null);
  useEffect(() => {
    drawGridToCanvas(ref.current, grid, scale, hotspot);
  }, [grid, scale, hotspot]);
  return (
    <div className="preview-box">
      <div className={`preview-surface ${bgClass}`}>
        <canvas ref={ref} style={{ width: SIZE * scale, height: SIZE * scale }} />
      </div>
      <span>{label}</span>
    </div>
  );
}

export default function App() {
  const dottingRef = useRef(null);
  const { undo, redo, clear, setLayers } = useDotting(dottingRef);
  const { changeBrushColor, changeBrushTool, brushTool, brushColor } = useBrush(dottingRef);
  const { addDataChangeListener, removeDataChangeListener, addHoverPixelChangeListener, removeHoverPixelChangeListener } =
    useHandlers(dottingRef);

  const [icons, setIcons] = useState([]);
  const [stats, setStats] = useState({ total: 0, human: 0, ai: 0, missing: 0, cursor: 0 });
  const [gamePalette, setGamePalette] = useState([]);
  const [filterStatus, setFilterStatus] = useState("all");
  const [filterCat, setFilterCat] = useState("all");
  const [search, setSearch] = useState("");
  const [selectedId, setSelectedId] = useState(null);
  const [iconDetail, setIconDetail] = useState(null);
  const [editGrid, setEditGrid] = useState(() => emptyGrid());
  const [dirty, setDirty] = useState(false);
  const [saving, setSaving] = useState(false);
  const [thumbBust, setThumbBust] = useState(0);

  // Reference underlay state (NEVER exported to final saved PNG)
  const [showAiRef, setShowAiRef] = useState(true);
  const [aiRefOpacity, setAiRefOpacity] = useState(0.35);
  const [showGrid, setShowGrid] = useState(true);

  // Extra modes: eyedropper & cursor hotspot picker
  const [eyedropperActive, setEyedropperActive] = useState(false);
  const [hotspotPickActive, setHotspotPickActive] = useState(false);
  const [hotspot, setHotspot] = useState({ x: 2, y: 2 });
  const [hoverCoord, setHoverCoord] = useState(null);
  const [toast, setToast] = useState("");

  // New icon modal
  const [createOpen, setCreateOpen] = useState(false);
  const [newId, setNewId] = useState("");
  const [newLabel, setNewLabel] = useState("");
  const [newCat, setNewCat] = useState("item");

  const editGridRef = useRef(editGrid);
  editGridRef.current = editGrid;
  const hoverCoordRef = useRef(hoverCoord);
  hoverCoordRef.current = hoverCoord;

  const showToast = useCallback((msg) => {
    setToast(msg);
    window.clearTimeout(window.__iconStudioToast);
    window.__iconStudioToast = window.setTimeout(() => setToast(""), 2400);
  }, []);

  const fetchIconList = useCallback(async (keepSelected = true) => {
    const res = await fetch("/api/icons");
    const data = await res.json();
    setIcons(data.icons || []);
    setStats(data.stats || { total: 0, human: 0, ai: 0, missing: 0, cursor: 0 });
    setGamePalette(data.palette || []);
    if (!keepSelected && data.icons?.length) {
      setSelectedId((prev) => prev || data.icons[0].id);
    }
  }, []);

  useEffect(() => {
    fetchIconList(false);
  }, [fetchIconList]);

  const applyLayersToDotting = useCallback(
    (aiPixels, humanPixels, refVisible, refAlpha) => {
      const refArr = gridToDottingArray(refVisible && aiPixels ? aiPixels : emptyGrid(), refAlpha);
      const editArr = gridToDottingArray(humanPixels || emptyGrid(), null);
      if (dottingRef.current) {
        dottingRef.current.setLayers([
          { id: REF_LAYER_ID, data: refArr },
          { id: EDIT_LAYER_ID, data: editArr },
        ]);
        dottingRef.current.setCurrentLayer(EDIT_LAYER_ID);
      }
    },
    []
  );

  // Load selected icon details
  useEffect(() => {
    if (!selectedId) return;
    let cancelled = false;
    (async () => {
      const res = await fetch(`/api/icon/${encodeURIComponent(selectedId)}`);
      if (!res.ok || cancelled) return;
      const detail = await res.json();
      if (cancelled) return;
      setIconDetail(detail);
      setHotspot(detail.hotspot || { x: 2, y: 2 });
      setEyedropperActive(false);
      setHotspotPickActive(false);
      // If human version exists, load it; if AI-only, start with empty edit canvas over semi-transparent AI reference
      const initialEdit = detail.hasHuman && detail.humanPixels ? detail.humanPixels : emptyGrid();
      setEditGrid(initialEdit);
      setDirty(false);
      applyLayersToDotting(detail.aiPixels, initialEdit, showAiRef, aiRefOpacity);
    })();
    return () => {
      cancelled = true;
    };
  }, [selectedId, applyLayersToDotting]);

  // Update AI reference underlay visibility / opacity without losing current edits
  const updateRefUnderlay = useCallback(
    (nextVisible, nextOpacity) => {
      if (!iconDetail) return;
      const currentLayers = dottingRef.current?.getLayers?.() || [];
      const editLayer = currentLayers.find((l) => l.id === EDIT_LAYER_ID);
      const liveEdit = editLayer ? dottingLayerToGrid(editLayer.data) : editGridRef.current;
      applyLayersToDotting(iconDetail.aiPixels, liveEdit, nextVisible, nextOpacity);
    },
    [iconDetail, applyLayersToDotting]
  );

  // Subscribe to dotting data changes (only track EDIT_LAYER_ID, never REF_LAYER_ID)
  useEffect(() => {
    const onDataChange = ({ layerId, data }) => {
      if (layerId !== EDIT_LAYER_ID) return;
      const grid = dottingLayerToGrid(data);
      setEditGrid(grid);
      setDirty(true);
    };
    const onHover = ({ indices }) => {
      if (indices && indices.rowIndex >= 0 && indices.rowIndex < SIZE && indices.columnIndex >= 0 && indices.columnIndex < SIZE) {
        setHoverCoord({ x: indices.columnIndex, y: indices.rowIndex });
      } else {
        setHoverCoord(null);
      }
    };
    addDataChangeListener(onDataChange);
    addHoverPixelChangeListener(onHover);
    return () => {
      removeDataChangeListener(onDataChange);
      removeHoverPixelChangeListener(onHover);
    };
  }, [addDataChangeListener, removeDataChangeListener, addHoverPixelChangeListener, removeHoverPixelChangeListener]);

  const handleCopyAiToEdit = () => {
    if (!iconDetail?.aiPixels) return;
    const copy = iconDetail.aiPixels.map((row) => [...row]);
    setEditGrid(copy);
    setDirty(true);
    applyLayersToDotting(iconDetail.aiPixels, copy, showAiRef, aiRefOpacity);
    showToast("已将 AI 原版像素载入可编辑画布");
  };

  const handleClearEdit = () => {
    const blank = emptyGrid();
    setEditGrid(blank);
    setDirty(true);
    if (dottingRef.current) {
      dottingRef.current.setCurrentLayer(EDIT_LAYER_ID);
      clear();
    }
    showToast("已清空编辑画布（底层 AI 参考图保持不变）");
  };

  const handleSave = useCallback(async () => {
    if (!iconDetail || saving) return;
    setSaving(true);
    try {
      const currentLayers = dottingRef.current?.getLayers?.() || [];
      const editLayer = currentLayers.find((l) => l.id === EDIT_LAYER_ID);
      const gridToSave = editLayer ? dottingLayerToGrid(editLayer.data) : editGridRef.current;
      const payload = {
        pixels: gridToSave,
        label: iconDetail.label,
        category: iconDetail.category,
      };
      if (iconDetail.isCursor) {
        payload.hotspot = hotspot;
      }
      const res = await fetch(`/api/icon/${encodeURIComponent(iconDetail.id)}/save`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || "保存失败");
      setIcons(data.icons || []);
      setStats(data.stats || stats);
      setIconDetail((prev) =>
        prev ? { ...prev, status: "human", hasHuman: true, humanPixels: gridToSave, hotspot: payload.hotspot || prev.hotspot } : prev
      );
      setDirty(false);
      setThumbBust((v) => v + 1);
      showToast(`已保存「${iconDetail.label}」为人工版并更新游戏图集 (${data.atlasCount} 个图标)`);
    } catch (err) {
      showToast(`保存失败：${err.message}`);
    } finally {
      setSaving(false);
    }
  }, [iconDetail, saving, hotspot, stats, showToast]);

  const handleRevertToAi = async () => {
    if (!iconDetail || !iconDetail.hasHuman || !iconDetail.hasAi) return;
    const res = await fetch(`/api/icon/${encodeURIComponent(iconDetail.id)}/revert`, { method: "POST" });
    const data = await res.json();
    if (!res.ok) {
      showToast(data.error || "还原失败");
      return;
    }
    setIcons(data.icons || []);
    setStats(data.stats || stats);
    const blank = emptyGrid();
    setEditGrid(blank);
    setDirty(false);
    setIconDetail((prev) => (prev ? { ...prev, status: "ai", hasHuman: false, humanPixels: null } : prev));
    applyLayersToDotting(iconDetail.aiPixels, blank, showAiRef, aiRefOpacity);
    setThumbBust((v) => v + 1);
    showToast(`已还原「${iconDetail.label}」为 AI 原版`);
  };

  const handleCreateIcon = async (e) => {
    e.preventDefault();
    const res = await fetch("/api/icons/create", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        id: newId,
        label: newLabel || newId,
        category: newCat,
        isCursor: newCat === "cursor",
      }),
    });
    const data = await res.json();
    if (!res.ok) {
      showToast(data.error || "创建失败");
      return;
    }
    setIcons(data.icons || []);
    setStats(data.stats || stats);
    setCreateOpen(false);
    setNewId("");
    setNewLabel("");
    setSelectedId(data.id);
    setThumbBust((v) => v + 1);
    showToast(`已创建新图标 ${data.id}`);
  };

  // Click handler on dotting wrapper for eyedropper / hotspot picker
  const handleStageMouseDownCapture = (e) => {
    if (!eyedropperActive && !hotspotPickActive) return;
    const coord = hoverCoordRef.current;
    if (!coord) return;
    e.stopPropagation();
    e.preventDefault();
    if (hotspotPickActive) {
      setHotspot({ x: coord.x, y: coord.y });
      setHotspotPickActive(false);
      setDirty(true);
      showToast(`已设置鼠标热点为 (${coord.x}, ${coord.y})`);
      return;
    }
    if (eyedropperActive) {
      const picked =
        editGridRef.current?.[coord.y]?.[coord.x] ||
        iconDetail?.aiPixels?.[coord.y]?.[coord.x] ||
        "";
      if (picked && picked.startsWith("#")) {
        changeBrushColor(picked.slice(0, 7));
        showToast(`吸取颜色 ${picked.slice(0, 7)}`);
      }
      setEyedropperActive(false);
      changeBrushTool(BrushTool.DOT);
    }
  };

  // Keyboard shortcuts
  useEffect(() => {
    const onKeyDown = (e) => {
      if (e.target.tagName === "INPUT" || e.target.tagName === "SELECT" || e.target.tagName === "TEXTAREA") return;
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "s") {
        e.preventDefault();
        handleSave();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "z") {
        e.preventDefault();
        if (e.shiftKey) redo();
        else undo();
        return;
      }
      const k = e.key.toLowerCase();
      if (k === "b") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(BrushTool.DOT); }
      else if (k === "e") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(BrushTool.ERASER); }
      else if (k === "g") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(BrushTool.PAINT_BUCKET); }
      else if (k === "l") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(BrushTool.LINE); }
      else if (k === "r") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(e.shiftKey ? BrushTool.RECTANGLE_FILLED : BrushTool.RECTANGLE); }
      else if (k === "o") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(e.shiftKey ? BrushTool.ELLIPSE_FILLED : BrushTool.ELLIPSE); }
      else if (k === "s") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(BrushTool.SELECT); }
      else if (k === "h") { setEyedropperActive(false); setHotspotPickActive(false); changeBrushTool(BrushTool.NONE); }
      else if (k === "i") { setHotspotPickActive(false); setEyedropperActive((v) => !v); }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [handleSave, undo, redo, changeBrushTool]);

  const filteredIcons = useMemo(() => {
    const q = search.trim().toLowerCase();
    return icons.filter((ic) => {
      if (filterStatus !== "all" && ic.status !== filterStatus) return false;
      if (filterCat !== "all" && ic.category !== filterCat) return false;
      if (q && !ic.id.toLowerCase().includes(q) && !ic.label.toLowerCase().includes(q)) return false;
      return true;
    });
  }, [icons, filterStatus, filterCat, search]);

  const aiPalette = useMemo(() => extractPalette(iconDetail?.aiPixels), [iconDetail]);
  const cursorCssValue = useMemo(() => {
    if (!iconDetail?.isCursor) return "default";
    const url = gridToCursorDataUrl(editGrid);
    return `url("${url}") ${hotspot.x} ${hotspot.y}, auto`;
  }, [iconDetail, editGrid, hotspot]);

  const humanPct = stats.total > 0 ? Math.round((stats.human / stats.total) * 100) : 0;

  return (
    <div className="studio-shell">
      <header className="topbar">
        <div className="brand">
          <span>Pixel Icon Studio</span>
          <span className="brand-pill">32×32 · Dotting Engine</span>
        </div>

        <div className="progress-wrap">
          <span>
            人工已优化 <strong>{stats.human}</strong> / {stats.total}（AI 待改 {stats.ai}
            {stats.missing > 0 ? ` · 缺失 ${stats.missing}` : ""}）
          </span>
          <div className="progress-bar">
            <div className="progress-fill" style={{ width: `${humanPct}%` }} />
          </div>
          <span>{humanPct}%</span>
        </div>

        <div className="topbar-actions">
          <button className="btn" onClick={() => setCreateOpen(true)}>
            + 新建 32×32 图标
          </button>
          <button className="btn" onClick={() => fetchIconList(true)}>
            刷新列表
          </button>
        </div>
      </header>

      <div className="main-grid">
        {/* Left Sidebar: Classification & Search */}
        <aside className="sidebar">
          <div className="sidebar-controls">
            <input
              className="search-input"
              placeholder="搜索图标中文名或 ID..."
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
            <div className="filter-tabs">
              <button
                className={`filter-tab ${filterStatus === "all" ? "active" : ""}`}
                onClick={() => setFilterStatus("all")}
              >
                全部 {stats.total}
              </button>
              <button
                className={`filter-tab ${filterStatus === "ai" ? "active" : ""}`}
                onClick={() => setFilterStatus("ai")}
              >
                AI 原版 {stats.ai}
              </button>
              <button
                className={`filter-tab ${filterStatus === "human" ? "active" : ""}`}
                onClick={() => setFilterStatus("human")}
              >
                人工已改 {stats.human}
              </button>
              <button
                className={`filter-tab ${filterStatus === "missing" ? "active" : ""}`}
                onClick={() => setFilterStatus("missing")}
              >
                待补绘 {stats.missing}
              </button>
            </div>
            <div className="cat-row">
              {[
                ["all", "全分类"],
                ["item", "物品"],
                ["cursor", "光标"],
                ["buff", "状态"],
                ["ui", "UI"],
              ].map(([cid, cname]) => (
                <button
                  key={cid}
                  className={`cat-chip ${filterCat === cid ? "active" : ""}`}
                  onClick={() => setFilterCat(cid)}
                >
                  {cname}
                </button>
              ))}
            </div>
          </div>

          <div className="icon-list">
            {filteredIcons.map((ic) => (
              <button
                key={ic.id}
                className={`icon-card ${selectedId === ic.id ? "selected" : ""}`}
                onClick={() => setSelectedId(ic.id)}
              >
                <div className="icon-thumb">
                  <img src={`/api/png/active/${ic.id}.png?t=${thumbBust}`} alt={ic.id} />
                </div>
                <div className="icon-meta">
                  <div className="icon-name">{ic.label}</div>
                  <div className="icon-id">{ic.id}</div>
                </div>
                <span className={`badge badge-${ic.status}`}>
                  {ic.status === "human" ? "人工" : ic.status === "ai" ? "AI" : "缺失"}
                </span>
              </button>
            ))}
          </div>
        </aside>

        {/* Center Workspace: Dotting Canvas + AI Reference Underlay */}
        <main className="workspace">
          <div className="toolbar">
            <div className="tool-group">
              {TOOLS.map((t) => (
                <button
                  key={t.id}
                  title={`${t.label} (${t.key})`}
                  className={`btn ${!eyedropperActive && !hotspotPickActive && brushTool === t.id ? "active" : ""}`}
                  onClick={() => {
                    setEyedropperActive(false);
                    setHotspotPickActive(false);
                    changeBrushTool(t.id);
                  }}
                >
                  {t.label}
                </button>
              ))}
              <button
                title="吸管取色 (I)"
                className={`btn ${eyedropperActive ? "active" : ""}`}
                onClick={() => {
                  setHotspotPickActive(false);
                  setEyedropperActive((v) => !v);
                }}
              >
                吸管
              </button>
            </div>

            <div className="tool-group">
              <button className="btn" onClick={undo} title="撤销 (Ctrl/Cmd+Z)">
                撤销
              </button>
              <button className="btn" onClick={redo} title="重做 (Ctrl/Cmd+Shift+Z)">
                重做
              </button>
              <button className={`btn ${showGrid ? "active" : ""}`} onClick={() => setShowGrid((v) => !v)}>
                网格
              </button>
            </div>

            <div className="tool-group">
              <button className="btn" onClick={handleCopyAiToEdit} disabled={!iconDetail?.hasAi}>
                载入 AI 到画布
              </button>
              <button className="btn" onClick={handleClearEdit}>
                清空画布
              </button>
            </div>

            <div className="tool-group">
              <button className="btn btn-primary" onClick={handleSave} disabled={!iconDetail || saving}>
                {saving ? "保存中..." : dirty ? "保存为人工版 *" : "保存为人工版"}
              </button>
              {iconDetail?.hasHuman && iconDetail?.hasAi && (
                <button className="btn btn-danger" onClick={handleRevertToAi}>
                  还原 AI 版
                </button>
              )}
            </div>
          </div>

          <div className="ref-bar">
            <div className="ref-controls">
              <label>
                <input
                  type="checkbox"
                  checked={showAiRef}
                  disabled={!iconDetail?.hasAi}
                  onChange={(e) => {
                    const next = e.target.checked;
                    setShowAiRef(next);
                    updateRefUnderlay(next, aiRefOpacity);
                  }}
                />
                <span>底层半透明 AI 原版参考（不导出）</span>
              </label>
              <label>
                <span>透明度 {Math.round(aiRefOpacity * 100)}%</span>
                <input
                  type="range"
                  min={0.08}
                  max={0.85}
                  step={0.05}
                  disabled={!iconDetail?.hasAi || !showAiRef}
                  value={aiRefOpacity}
                  onChange={(e) => {
                    const next = parseFloat(e.target.value);
                    setAiRefOpacity(next);
                    updateRefUnderlay(showAiRef, next);
                  }}
                />
              </label>
            </div>
            <div style={{ color: "var(--muted)" }}>
              {iconDetail ? (
                <>
                  当前：<strong>{iconDetail.label}</strong> ({iconDetail.id}) ·{" "}
                  {iconDetail.status === "human" ? "人工已精修" : iconDetail.status === "ai" ? "AI 原版（可直接描摹或载入修改）" : "待补绘"}
                </>
              ) : (
                "请从左侧选择一个图标"
              )}
            </div>
          </div>

          <div className="canvas-stage">
            <div
              className="dotting-frame"
              style={{
                cursor: eyedropperActive || hotspotPickActive ? "crosshair" : "default",
              }}
              onMouseDownCapture={handleStageMouseDownCapture}
            >
              <Dotting
                ref={dottingRef}
                width={560}
                height={560}
                isGridFixed={true}
                minRowCount={SIZE}
                maxRowCount={SIZE}
                minColumnCount={SIZE}
                maxColumnCount={SIZE}
                gridSquareLength={16}
                initAutoScale={true}
                isGridVisible={showGrid}
                gridStrokeColor="rgba(255,255,255,0.12)"
                backgroundColor="transparent"
                defaultPixelColor=""
                brushColor={brushColor}
                initLayers={[
                  { id: REF_LAYER_ID, data: gridToDottingArray(emptyGrid()) },
                  { id: EDIT_LAYER_ID, data: gridToDottingArray(emptyGrid()) },
                ]}
              />
            </div>
          </div>

          <div className="status-strip">
            <span>
              坐标：{hoverCoord ? `(${hoverCoord.x}, ${hoverCoord.y})` : "-"} · 画布固定 32×32 · 滚轮缩放 / 抓手(H)平移
            </span>
            <span>快捷键：B画笔 · E橡皮 · G油漆桶 · I吸管 · L直线 · R矩形 · O椭圆 · S选区 · Ctrl/Cmd+S保存</span>
          </div>
        </main>

        {/* Right Inspector: Previews, Palette & Cursor Hotspot */}
        <aside className="inspector">
          <div className="card">
            <div className="card-title">
              <span>实时导出预览（不含参考底图）</span>
              <span>32×32</span>
            </div>
            <div className="preview-row">
              <PixelPreview grid={editGrid} scale={1} bgClass="dark" label="1× 深色UI" />
              <PixelPreview grid={editGrid} scale={2} bgClass="dark" label="2× 深色UI" hotspot={iconDetail?.isCursor ? hotspot : null} />
              <PixelPreview grid={editGrid} scale={2} bgClass="grass" label="2× 草地" />
            </div>
          </div>

          {iconDetail?.hasAi && (
            <div className="card">
              <div className="card-title">
                <span>AI 原版对照</span>
                <span>只读基准</span>
              </div>
              <div className="preview-row">
                <PixelPreview grid={iconDetail.aiPixels} scale={2} bgClass="dark" label="AI 原版 2×" />
                <PixelPreview grid={editGrid} scale={2} bgClass="dark" label="当前编辑 2×" />
              </div>
            </div>
          )}

          {iconDetail?.isCursor && (
            <div className="card">
              <div className="card-title">
                <span>鼠标光标热点 & 手感测试</span>
                <span>
                  ({hotspot.x}, {hotspot.y})
                </span>
              </div>
              <div className="hotspot-inputs">
                <label>
                  X{" "}
                  <input
                    type="number"
                    min={0}
                    max={SIZE - 1}
                    value={hotspot.x}
                    onChange={(e) => {
                      setHotspot((h) => ({ ...h, x: Math.max(0, Math.min(SIZE - 1, Number(e.target.value) || 0)) }));
                      setDirty(true);
                    }}
                  />
                </label>
                <label>
                  Y{" "}
                  <input
                    type="number"
                    min={0}
                    max={SIZE - 1}
                    value={hotspot.y}
                    onChange={(e) => {
                      setHotspot((h) => ({ ...h, y: Math.max(0, Math.min(SIZE - 1, Number(e.target.value) || 0)) }));
                      setDirty(true);
                    }}
                  />
                </label>
                <button
                  className={`btn ${hotspotPickActive ? "active" : ""}`}
                  onClick={() => {
                    setEyedropperActive(false);
                    setHotspotPickActive((v) => !v);
                  }}
                >
                  画布点选
                </button>
              </div>
              <div className="cursor-test-pad" style={{ cursor: cursorCssValue }}>
                把鼠标移到这里实时测试光标效果
              </div>
            </div>
          )}

          <div className="card">
            <div className="card-title">
              <span>当前画笔颜色</span>
              <span>{brushColor}</span>
            </div>
            <div className="color-row">
              <input
                type="color"
                value={brushColor?.startsWith("#") ? brushColor.slice(0, 7) : "#f1e8cc"}
                onChange={(e) => changeBrushColor(e.target.value)}
              />
              <input
                className="color-hex"
                value={brushColor || ""}
                onChange={(e) => {
                  const v = e.target.value;
                  if (/^#[0-9a-fA-F]{6}$/.test(v)) changeBrushColor(v);
                }}
              />
            </div>

            {aiPalette.length > 0 && (
              <>
                <div className="card-title" style={{ marginTop: 6 }}>
                  <span>本图标 AI 配色</span>
                </div>
                <div className="palette-grid">
                  {aiPalette.map((c) => (
                    <button
                      key={c}
                      className={`swatch ${brushColor?.toLowerCase() === c ? "active" : ""}`}
                      style={{ background: c }}
                      title={c}
                      onClick={() => changeBrushColor(c)}
                    />
                  ))}
                </div>
              </>
            )}

            <div className="card-title" style={{ marginTop: 6 }}>
              <span>游戏标准像素色板</span>
            </div>
            <div className="palette-grid">
              {gamePalette.map((c) => (
                <button
                  key={c}
                  className={`swatch ${brushColor?.toLowerCase() === c.toLowerCase() ? "active" : ""}`}
                  style={{ background: c }}
                  title={c}
                  onClick={() => changeBrushColor(c)}
                />
              ))}
            </div>
          </div>
        </aside>
      </div>

      {createOpen && (
        <div className="modal-backdrop" onClick={() => setCreateOpen(false)}>
          <form className="modal-box" onClick={(e) => e.stopPropagation()} onSubmit={handleCreateIcon}>
            <div style={{ fontWeight: 700, fontSize: 15 }}>新建 32×32 图标</div>
            <div className="form-field">
              <label>图标 ID（英文/数字/下划线，与物品 ID 一致即可自动匹配）</label>
              <input
                required
                placeholder="例如：fire_staff 或 cursor_aim"
                value={newId}
                onChange={(e) => setNewId(e.target.value)}
              />
            </div>
            <div className="form-field">
              <label>显示名称（中文备注）</label>
              <input
                placeholder="例如：火焰法杖"
                value={newLabel}
                onChange={(e) => setNewLabel(e.target.value)}
              />
            </div>
            <div className="form-field">
              <label>分类</label>
              <select value={newCat} onChange={(e) => setNewCat(e.target.value)}>
                <option value="item">物品 (item)</option>
                <option value="cursor">鼠标光标 (cursor)</option>
                <option value="buff">状态图标 (buff)</option>
                <option value="ui">界面图标 (ui)</option>
              </select>
            </div>
            <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
              <button type="button" className="btn" onClick={() => setCreateOpen(false)}>
                取消
              </button>
              <button type="submit" className="btn btn-primary">
                创建并开始绘制
              </button>
            </div>
          </form>
        </div>
      )}

      {toast && <div className="toast">{toast}</div>}
    </div>
  );
}
