#!/usr/bin/env python3
"""
Generate the EVM metrics data-flow artifacts:

  - evm_metrics_data_flow.json   (machine-readable)
  - evm_metrics_data_flow.html   (interactive viewer)

Walks models/core/evm, models/metrics/evm, models/quality_hub and extracts
ref() + source() edges. External nodes (gold_<chain>_*, dim_*, LEGACY_PROD.*)
are represented in the graph as out-of-scope nodes so the boundary is explicit.

Run from `nextgen_dbt/`:

    python3 documentation/metrics/data_flow/generate.py

The JSON schema is stable (see top of file output: `version`). The HTML embeds
the JSON inline and uses vis-network from CDN — no build step.
"""
from __future__ import annotations

import json
import os
import re
import sys
from datetime import date

VERSION = "1.0.0"
SCOPE_DIRS = ["core/evm", "metrics/evm", "quality_hub"]

REF_RE = re.compile(r"ref\(\s*['\"]([^'\"]+)['\"]\s*\)")
SRC_RE = re.compile(r"source\(\s*['\"]([^'\"]+)['\"]\s*,\s*['\"]([^'\"]+)['\"]\s*\)")
# Match top-level config keys we care about, anywhere in the file. Robust against
# nested dict / macro-call config bodies that break a regex on the full block.
CFG_KEY_RE = re.compile(
    r"""\b(alias|database|schema|materialized|snowflake_warehouse)\s*=\s*["']([^"']+)["']"""
)

LAYER_ORDER = [
    "raw_sources", "core_fact_base", "core_fact_derived", "core_view",
    "metrics_view", "metrics_breakdown", "cube_daily", "cube_weekly", "cube_monthly",
    "qh_comparison_view", "qh_comparison_agg", "qh_external_pegs",
    "qh_migration_validation", "qh_shared",
]

LAYER_LABELS = {
    "raw_sources":             "Upstream sources (per-chain Gold, dims, prices)",
    "core_fact_base":          "Core facts — base layer",
    "core_fact_derived":       "Core facts — derived",
    "core_view":               "Core views (labeled / enriched / as-of)",
    "metrics_view":            "Metrics views (p2p)",
    "metrics_breakdown":       "Metrics breakdown views",
    "cube_daily":              "Daily metrics cubes (METRICS.EVM)",
    "cube_weekly":             "Weekly metrics cubes",
    "cube_monthly":            "Monthly metrics cubes",
    "qh_comparison_view":      "QH comparison views (legacy ↔ nextgen)",
    "qh_comparison_agg":       "QH comparison aggregates",
    "qh_external_pegs":        "QH external pegs (vs CoinGecko)",
    "qh_migration_validation": "QH migration validation (scaffolding)",
    "qh_shared":               "QH summary",
}

# Big sectors (background bands in the viewer) + per-category sub-band labels.
# Externals (raw_sources) are intentionally outside any sector — they're "upstream".
SECTOR_OF = {
    "core_fact_base":          ("evm_core",    "Facts (unified)"),
    "core_fact_derived":       ("evm_core",    "Facts (derived)"),
    "core_view":               ("evm_core",    "Labeled / enriched views"),
    "metrics_view":            ("evm_metrics", "Metrics views"),
    "metrics_breakdown":       ("evm_metrics", "Breakdowns"),
    "cube_daily":              ("evm_metrics", "Daily cubes"),
    "cube_weekly":             ("evm_metrics", "Weekly cubes"),
    "cube_monthly":            ("evm_metrics", "Monthly cubes"),
    "qh_comparison_view":      ("quality_hub", "Comparison views"),
    "qh_comparison_agg":       ("quality_hub", "Comparison aggs"),
    "qh_external_pegs":        ("quality_hub", "External pegs"),
    "qh_migration_validation": ("quality_hub", "Migration validation"),
    "qh_shared":               ("quality_hub", "Summary"),
}

SECTOR_META = {
    "evm_core":    {"label": "EVM Core",    "fill": "rgba(37,99,235,0.07)",  "text": "rgba(37,99,235,0.55)"},
    "evm_metrics": {"label": "EVM Metrics", "fill": "rgba(124,58,237,0.07)", "text": "rgba(124,58,237,0.55)"},
    "quality_hub": {"label": "Quality Hub", "fill": "rgba(220,38,38,0.07)",  "text": "rgba(220,38,38,0.6)"},
    "upstream":    {"label": "Upstream sources & dims", "fill": "rgba(100,116,139,0.10)", "text": "rgba(71,85,105,0.7)"},
}

CAT_STYLE = {
    "raw_sources":             {"color": "#9ca3af", "level": 0, "group": "Upstream"},
    "core_fact_base":          {"color": "#1e40af", "level": 1, "group": "Core facts (unified)"},
    "core_fact_derived":       {"color": "#2563eb", "level": 2, "group": "Core facts (derived)"},
    "core_view":               {"color": "#60a5fa", "level": 3, "group": "Core views"},
    "metrics_view":            {"color": "#7c3aed", "level": 4, "group": "Metrics views"},
    "metrics_breakdown":       {"color": "#8b5cf6", "level": 4, "group": "Breakdowns"},
    "cube_daily":              {"color": "#059669", "level": 5, "group": "Daily cubes"},
    "cube_weekly":             {"color": "#10b981", "level": 6, "group": "Weekly cubes"},
    "cube_monthly":            {"color": "#34d399", "level": 6, "group": "Monthly cubes"},
    "qh_comparison_view":      {"color": "#ea580c", "level": 7, "group": "QH comparison views"},
    "qh_comparison_agg":       {"color": "#dc2626", "level": 8, "group": "QH comparison aggs"},
    "qh_external_pegs":        {"color": "#db2777", "level": 8, "group": "QH external pegs"},
    "qh_migration_validation": {"color": "#a16207", "level": 7, "group": "QH migration validation"},
    "qh_shared":               {"color": "#7f1d1d", "level": 9, "group": "QH summary"},
}

# Names that conceptually belong to EVM Core but live outside our scope dirs
# (macro-generated unified facts). Promoted from `raw_sources` → `core_fact_base`.
PROMOTED_CORE_FACT_BASE = {
    "fact_evm_events", "fact_evm_blocks", "fact_evm_transactions", "fact_evm_traces",
}

# Derived facts (live in core/evm/) and quasi-fact registries that consume base facts.
DERIVED_CORE_FACTS = {
    "fact_evm_decoded_events", "fact_evm_token_transfers",
    "fact_evm_native_transfers", "fact_evm_address_balances",
    "fact_evm_transfers", "fact_evm_address_balances_merge",
    "eoa_addresses",   # built from fact_evm_transactions — registry-style derived fact
}


def classify(path: str, name: str) -> str:
    p = path.replace("\\", "/")
    if "quality_hub/comparison" in p:
        return "qh_comparison_agg" if name.startswith("agg_") else "qh_comparison_view"
    if "quality_hub/external_pegs" in p: return "qh_external_pegs"
    if "quality_hub/migration_validation" in p: return "qh_migration_validation"
    if "quality_hub/_shared" in p: return "qh_shared"
    if "metrics/evm/cubes" in p:
        if name.startswith("agg_daily"):   return "cube_daily"
        if name.startswith("agg_weekly"):  return "cube_weekly"
        if name.startswith("agg_monthly"): return "cube_monthly"
    if "metrics/evm/breakdowns" in p: return "metrics_breakdown"
    if "metrics/evm" in p: return "metrics_view"
    if "core/evm" in p:
        if name.startswith("vw_"): return "core_view"
        if name in DERIVED_CORE_FACTS: return "core_fact_derived"
        return "core_fact_base"
    return "raw_sources"


def classify_external(name: str) -> str:
    if name.startswith(("dim_", "gold_protocol_contracts", "gold_address_labels",
                        "gold_events_metadata", "gold_token_metadata",
                        "gold_chains_metadata", "silver_chains_metadata",
                        "int_metadata_recency")):
        return "dim"
    if name.startswith("gold_"): return "gold_chain"
    if "coingecko" in name or "pricing" in name or "price" in name: return "pricing"
    return "other"


def build_graph(project_root: str) -> dict:
    models_root = os.path.join(project_root, "models")
    models: dict[str, dict] = {}

    for d in SCOPE_DIRS:
        full = os.path.join(models_root, d)
        for r, _, files in os.walk(full):
            for fn in files:
                if not fn.endswith(".sql"):
                    continue
                fp = os.path.join(r, fn)
                with open(fp) as fh:
                    sql = fh.read()
                name = fn[:-4]
                refs = sorted(set(REF_RE.findall(sql)))
                sources = sorted(set(f"{s[0]}.{s[1]}" for s in SRC_RE.findall(sql)))
                cfg: dict = {}
                # First match wins per key — config() at top of file is canonical.
                for k, v in CFG_KEY_RE.findall(sql):
                    cfg.setdefault(k, v)
                rel = os.path.relpath(fp, project_root)
                fqn = (f"{cfg['database']}.{cfg['schema']}.{cfg.get('alias', name)}"
                       if cfg.get("database") and cfg.get("schema") else None)
                cat = classify(rel, name)
                sector_id, subsector_label = SECTOR_OF.get(cat, (None, None))
                models[name] = {
                    "id": name,
                    "label": name,
                    "path": rel,
                    "category": cat,
                    "sector": sector_id,
                    "subsector": subsector_label,
                    "refs": refs,
                    "sources": sources,
                    "materialized": cfg.get("materialized"),
                    "warehouse": cfg.get("snowflake_warehouse"),
                    "fqn": fqn,
                }

    externals: dict[str, dict] = {}
    for m in list(models.values()):  # snapshot — models may grow via PROMOTED_CORE_FACT_BASE
        for r in m["refs"]:
            if r in models or r in externals:
                continue
            # Promote known unified EVM facts (macro-generated, file lives outside scope)
            # into EVM Core's "Facts (unified)" column instead of leaving them as externals.
            if r in PROMOTED_CORE_FACT_BASE:
                cat = "core_fact_base"
                sector_id, subsector_label = SECTOR_OF[cat]
                models[r] = {
                    "id": r, "label": r, "path": None,
                    "category": cat, "sector": sector_id, "subsector": subsector_label,
                    "refs": [], "sources": [],
                    "materialized": "incremental", "warehouse": None,
                    "fqn": f"CORE.EVM.{r[len('fact_evm_'):]}" if r.startswith("fact_evm_") else None,
                    "promoted": True,
                }
                continue
            externals[r] = {
                "id": r, "label": r, "category": "raw_sources",
                "kind": classify_external(r), "external": True, "fqn": None,
            }
        for s in m["sources"]:
            if s in models or s in externals:
                continue
            externals[s] = {
                "id": s, "label": s, "category": "raw_sources",
                "kind": "legacy" if "LEGACY" in s.upper() else "source",
                "external": True, "fqn": s,
            }

    edges = []
    for m in models.values():
        for r in m["refs"]:
            edges.append({"from": r, "to": m["id"], "kind": "ref"})
        for s in m["sources"]:
            edges.append({"from": s, "to": m["id"], "kind": "source"})

    nodes = list(models.values()) + list(externals.values())
    return {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "version": VERSION,
        "generated_at": date.today().isoformat(),
        "sectors": [{"id": sid, **meta} for sid, meta in SECTOR_META.items()],
        "scope": {
            "project": "nextgen_dbt",
            "vm": "evm",
            "directories": SCOPE_DIRS,
            "note": (
                "EVM metrics + QH data flow. Per-chain Gold facts, dim tables, "
                "pricing views, and LEGACY_PROD sources appear as out-of-scope "
                "nodes (`external: true`)."
            ),
        },
        "layers": [{"id": k, "label": LAYER_LABELS[k]} for k in LAYER_ORDER],
        "node_count": len(nodes),
        "edge_count": len(edges),
        "nodes": sorted(
            nodes,
            key=lambda n: (
                LAYER_ORDER.index(n["category"]) if n["category"] in LAYER_ORDER else 99,
                n["id"],
            ),
        ),
        "edges": sorted(edges, key=lambda e: (e["from"], e["to"])),
    }


HTML_TEMPLATE = r"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>EVM metrics data flow — nextgen_dbt</title>
<style>
  html, body { margin: 0; padding: 0; height: 100%; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; color: #0f172a; }
  header { background: #0f172a; color: #f8fafc; padding: 10px 16px; display: flex; align-items: baseline; gap: 16px; }
  header h1 { font-size: 14px; margin: 0; font-weight: 600; }
  header .meta { font-size: 12px; color: #94a3b8; }
  #app { display: grid; grid-template-columns: 280px 1fr; height: calc(100vh - 38px); }
  #sidebar { padding: 12px 14px; border-right: 1px solid #e2e8f0; overflow-y: auto; background: #f8fafc; font-size: 12px; }
  #sidebar h2 { font-size: 12px; text-transform: uppercase; letter-spacing: 0.5px; color: #64748b; margin: 12px 0 6px; }
  #search { width: 100%; padding: 6px 8px; font-size: 12px; border: 1px solid #cbd5e1; border-radius: 4px; box-sizing: border-box; }
  .legend-item { display: flex; align-items: center; gap: 8px; padding: 3px 0; cursor: pointer; }
  .legend-item input { margin: 0; }
  .swatch { display: inline-block; width: 14px; height: 14px; border-radius: 3px; }
  .legend-label { font-size: 12px; }
  main { height: 100%; position: relative; overflow: hidden; }
  #network { width: 100%; height: 100%; background: #fff; }
  #details { position: absolute; right: 16px; top: 56px; width: 320px; max-height: 70vh; overflow-y: auto;
             background: #fff; border: 1px solid #e2e8f0; border-radius: 6px; padding: 12px; font-size: 12px;
             box-shadow: 0 4px 12px rgba(15, 23, 42, 0.08); display: none; }
  #details h3 { margin: 0 0 8px; font-size: 13px; font-family: monospace; word-break: break-all; }
  #details .field { margin: 4px 0; }
  #details .field-key { color: #64748b; }
  #details code { background: #f1f5f9; padding: 1px 4px; border-radius: 3px; font-size: 11px; word-break: break-all; }
  .controls { display: flex; gap: 6px; margin-top: 8px; }
  .controls button { font-size: 11px; padding: 4px 8px; border: 1px solid #cbd5e1; background: #fff; border-radius: 4px; cursor: pointer; }
  .controls button:hover { background: #f1f5f9; }
  .layout-btn.active { background: #0f172a; color: #f8fafc; border-color: #0f172a; }
  .edge-legend { font-size: 11px; color: #64748b; margin-top: 12px; line-height: 1.6; }
  .edge-legend .solid-line { display: inline-block; width: 28px; border-top: 2px solid #94a3b8; vertical-align: middle; }
  .edge-legend .dashed-line { display: inline-block; width: 28px; border-top: 2px dashed #94a3b8; vertical-align: middle; }
</style>
<script src="https://unpkg.com/vis-network@9.1.9/standalone/umd/vis-network.min.js"></script>
</head>
<body>
<header>
  <h1>EVM metrics data flow — nextgen_dbt</h1>
  <span class="meta">__NODE_COUNT__ nodes · __EDGE_COUNT__ edges · generated __DATE__</span>
</header>
<div id="app">
  <aside id="sidebar">
    <h2>Search</h2>
    <input id="search" type="search" placeholder="filter nodes by name…">
    <h2>Layers</h2>
    __LEGEND__
    <div class="controls">
      <button id="show-all">show all</button>
      <button id="hide-all">hide all</button>
      <button id="fit">fit</button>
    </div>
    <h2>Layout</h2>
    <div class="controls" style="margin-top:4px;">
      <button id="layout-cluster" class="layout-btn active">Cluster</button>
      <button id="layout-hierarchical" class="layout-btn">Hierarchical</button>
    </div>
    <h2>Edge types</h2>
    <div class="edge-legend">
      <div><span class="solid-line"></span> &nbsp; <code>ref()</code></div>
      <div><span class="dashed-line"></span> &nbsp; <code>source()</code></div>
    </div>
    <h2>About</h2>
    <p style="line-height:1.5;color:#475569;">
      Click a node for details. External (gray) nodes are out of scope —
      per-chain Gold facts, dim tables, pricing views, legacy sources.
      Companion to <code>quality_hub_input_inventory.md</code>.
    </p>
  </aside>
  <main>
    <div id="network"></div>
    <div id="details"></div>
  </main>
</div>
<script>
const GRAPH = __GRAPH__;
const NODES = __NODES__;
const EDGES = __EDGES__;
const nodesDS = new vis.DataSet(NODES);
const edgesDS = new vis.DataSet(EDGES);
const container = document.getElementById("network");

// Cluster mode: hierarchical LR with tight within-column packing so same-category
// nodes group vertically, and wide between-column spacing so layers stay distinct.
const CLUSTER_OPTIONS = {
  layout: {
    hierarchical: {
      enabled: true,
      direction: "LR",
      sortMethod: "directed",
      shakeTowards: "leaves",
      levelSeparation: 360,
      nodeSpacing: 55,
      treeSpacing: 220,
      blockShifting: true,
      edgeMinimization: true,
      parentCentralization: false,
    },
  },
  nodes: { shape: "box", margin: 6, widthConstraint: { maximum: 220 } },
  edges: {
    arrows: { to: { scaleFactor: 0.5 } },
    smooth: { type: "cubicBezier", forceDirection: "horizontal", roundness: 0.5 },
  },
  physics: false,
  interaction: { hover: true, zoomView: true, dragNodes: true, multiselect: false },
};

// Hierarchical (strict pipeline) mode: classic L→R flow with more horizontal breathing room.
const HIERARCHICAL_OPTIONS = {
  layout: {
    hierarchical: {
      enabled: true, direction: "LR", sortMethod: "directed", shakeTowards: "roots",
      levelSeparation: 240, nodeSpacing: 120, treeSpacing: 200,
    },
  },
  nodes: { shape: "box", margin: 8, widthConstraint: { maximum: 240 } },
  edges: { arrows: { to: { scaleFactor: 0.5 } },
    smooth: { type: "cubicBezier", forceDirection: "horizontal", roundness: 0.3 } },
  physics: false,
  interaction: { hover: true, zoomView: true, dragNodes: true, multiselect: false },
};

const network = new vis.Network(container, { nodes: nodesDS, edges: edgesDS }, CLUSTER_OPTIONS);

// Move external (raw_sources) nodes into a horizontal grid at the bottom of the graph,
// so they form a visually-separate "Upstream sources & dims" band rather than crowding
// the leftmost column. Called after each layout pass.
function positionExternalsAtBottom() {
  const positions = network.getPositions();
  const inSectorPositions = GRAPH.nodes
    .filter(n => n.sector && n.sector !== "upstream")
    .map(n => positions[n.id])
    .filter(p => p && Number.isFinite(p.x));
  if (inSectorPositions.length === 0) return;
  const xMin = Math.min(...inSectorPositions.map(p => p.x));
  const xMax = Math.max(...inSectorPositions.map(p => p.x));
  const yMaxIn = Math.max(...inSectorPositions.map(p => p.y));

  const externals = GRAPH.nodes.filter(n => n.external);
  externals.sort((a, b) => (a.kind || "").localeCompare(b.kind || "") || a.id.localeCompare(b.id));

  const xSpan = Math.max(xMax - xMin, 800);
  const colWidth = 240;
  const cols = Math.max(3, Math.floor(xSpan / colWidth));
  const yStart = yMaxIn + 180;
  const yStep = 60;
  externals.forEach((n, i) => {
    const col = i % cols;
    const row = Math.floor(i / cols);
    const x = xMin + (col + 0.5) * (xSpan / cols);
    const y = yStart + row * yStep;
    network.moveNode(n.id, x, y);
  });
}

// Run after first hierarchical pass + after layout switches.
setTimeout(() => { positionExternalsAtBottom(); network.redraw(); network.fit(); }, 50);

// ---- Sector + sub-sector background bands ------------------------------------------------
// Computed dynamically from node positions after each layout pass so they stay aligned
// regardless of which mode (cluster/hierarchical) is active.
const SECTORS = Object.fromEntries(GRAPH.sectors.map(s => [s.id, s]));

// Quantile helper for outlier clipping (orphan nodes shouldn't stretch the band height).
function quantile(arr, q) {
  if (arr.length === 0) return 0;
  const sorted = [...arr].sort((a, b) => a - b);
  const pos = (sorted.length - 1) * q;
  const lo = Math.floor(pos), hi = Math.ceil(pos);
  if (lo === hi) return sorted[lo];
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}

function computeBands() {
  if (!network.body || !network.body.data) return null;
  const positions = network.getPositions();
  const sectorXs = {};
  const sectorYs = {};
  const subsectorXs = {};
  const allInSectorYs = [];
  const externalPositions = [];
  GRAPH.nodes.forEach(n => {
    const p = positions[n.id];
    if (!p) return;
    if (n.external) { externalPositions.push(p); return; }
    if (!n.sector) return;
    (sectorXs[n.sector] = sectorXs[n.sector] || []).push(p.x);
    (sectorYs[n.sector] = sectorYs[n.sector] || []).push(p.y);
    allInSectorYs.push(p.y);
    const sk = n.sector + "||" + (n.subsector || "");
    (subsectorXs[sk] = subsectorXs[sk] || []).push(p.x);
  });
  if (allInSectorYs.length === 0) return null;
  // Shared top edge so all sector headers line up. Per-sector bottom so each band
  // hugs its own nodes (e.g., orphan migration_validation nodes stay inside QH).
  const sharedYMin = Math.min(...allInSectorYs) - 40;
  const yHeaderPad = 90;

  const bigBands = Object.entries(sectorXs).map(([sid, xs]) => {
    const xMin = Math.min(...xs) - 90;
    const xMax = Math.max(...xs) + 90;
    const yMaxLocal = Math.max(...sectorYs[sid]) + 50;
    return {
      id: sid, meta: SECTORS[sid], xMin, xMax,
      yMin: sharedYMin - yHeaderPad,
      yMax: yMaxLocal,
    };
  }).sort((a, b) => a.xMin - b.xMin);

  // Compute sub-band positions and assign a stagger row to avoid label overlap.
  const subBandsBySector = {};
  Object.entries(subsectorXs).forEach(([k, xs]) => {
    const [sid, label] = k.split("||");
    if (!label) return;
    const xMid = xs.reduce((a, b) => a + b, 0) / xs.length;
    const xMin = Math.min(...xs);
    const xMax = Math.max(...xs);
    (subBandsBySector[sid] = subBandsBySector[sid] || []).push({ sectorId: sid, label, xMid, xMin, xMax });
  });
  const subBands = [];
  Object.values(subBandsBySector).forEach(arr => {
    arr.sort((a, b) => a.xMid - b.xMid);
    let lastEnd = -Infinity, row = 0;
    arr.forEach((b, i) => {
      const halfW = b.label.length * 4 + 12;
      if (b.xMid - halfW < lastEnd + 8) row = (row + 1) % 2;
      else row = 0;
      b.row = row;
      lastEnd = b.xMid + halfW;
      subBands.push(b);
    });
  });

  // Bottom band for externals (upstream sources & dims).
  let upstreamBand = null;
  if (externalPositions.length > 0) {
    const xMin = Math.min(...externalPositions.map(p => p.x)) - 90;
    const xMax = Math.max(...externalPositions.map(p => p.x)) + 90;
    const yMin = Math.min(...externalPositions.map(p => p.y)) - 50;
    const yMax = Math.max(...externalPositions.map(p => p.y)) + 50;
    upstreamBand = { meta: SECTORS["upstream"], xMin, xMax, yMin, yMax };
  }

  return { bigBands, subBands, upstreamBand, yHeaderPad, yMin: sharedYMin };
}

network.on("beforeDrawing", (ctx) => {
  const bands = computeBands();
  if (!bands) return;
  ctx.save();
  // Big sector fills + headers
  bands.bigBands.forEach(b => {
    ctx.fillStyle = b.meta.fill;
    ctx.fillRect(b.xMin, b.yMin, b.xMax - b.xMin, b.yMax - b.yMin);
    // Sector label at the top
    ctx.fillStyle = b.meta.text;
    ctx.font = 'bold 34px -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
    ctx.textAlign = "center";
    ctx.textBaseline = "top";
    ctx.fillText(b.meta.label, (b.xMin + b.xMax) / 2, b.yMin + 12);
    // Underline
    ctx.strokeStyle = b.meta.text;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.moveTo(b.xMin + 20, b.yMin + 58);
    ctx.lineTo(b.xMax - 20, b.yMin + 58);
    ctx.stroke();
  });
  // Upstream band (drawn first so big sector labels still read clearly above).
  if (bands.upstreamBand) {
    const b = bands.upstreamBand;
    ctx.fillStyle = b.meta.fill;
    ctx.fillRect(b.xMin, b.yMin, b.xMax - b.xMin, b.yMax - b.yMin);
    ctx.fillStyle = b.meta.text;
    ctx.font = 'bold 24px -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
    ctx.textAlign = "left";
    ctx.textBaseline = "top";
    ctx.fillText(b.meta.label, b.xMin + 14, b.yMin + 8);
  }

  // Sub-sector labels — staggered into two rows where they'd overlap horizontally.
  const subLabelBaseY = bands.yMin - 30;
  bands.subBands.forEach(b => {
    const meta = SECTORS[b.sectorId];
    if (!meta) return;
    ctx.fillStyle = meta.text;
    ctx.font = '600 12px -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
    ctx.textAlign = "center";
    ctx.textBaseline = "top";
    const yOffset = b.row === 1 ? 14 : 0;
    ctx.fillText(b.label, b.xMid, subLabelBaseY + yOffset);
  });
  ctx.restore();
});

// Trigger a redraw shortly after layout settles so bands render on first paint.
network.once("afterDrawing", () => setTimeout(() => network.redraw(), 0));

function setLayout(mode) {
  document.querySelectorAll(".layout-btn").forEach(b => b.classList.remove("active"));
  document.getElementById("layout-" + mode).classList.add("active");
  network.setOptions(mode === "cluster" ? CLUSTER_OPTIONS : HIERARCHICAL_OPTIONS);
  setTimeout(() => { positionExternalsAtBottom(); network.redraw(); network.fit(); }, 50);
}
document.getElementById("layout-cluster").addEventListener("click", () => setLayout("cluster"));
document.getElementById("layout-hierarchical").addEventListener("click", () => setLayout("hierarchical"));
// Defensive: force a redraw + fit once layout has settled and once again on resize.
function refit() { network.setSize("100%", "100%"); network.redraw(); network.fit(); }
window.addEventListener("load", refit);
window.addEventListener("resize", refit);
setTimeout(refit, 50);
document.getElementById("search").addEventListener("input", (e) => {
  const q = e.target.value.trim().toLowerCase();
  nodesDS.update(NODES.map(n => ({ id: n.id, hidden: q ? !n.id.toLowerCase().includes(q) : false })));
});
function applyCategoryFilter() {
  const enabled = new Set(Array.from(document.querySelectorAll(".cat-toggle:checked")).map(cb => cb.dataset.cat));
  nodesDS.update(NODES.map(n => ({ id: n.id, hidden: !enabled.has(n.group) })));
}
document.querySelectorAll(".cat-toggle").forEach(cb => cb.addEventListener("change", applyCategoryFilter));
document.getElementById("show-all").onclick = () => { document.querySelectorAll(".cat-toggle").forEach(cb => cb.checked = true); applyCategoryFilter(); };
document.getElementById("hide-all").onclick = () => { document.querySelectorAll(".cat-toggle").forEach(cb => cb.checked = false); applyCategoryFilter(); };
document.getElementById("fit").onclick = () => network.fit();
const detailsEl = document.getElementById("details");
const nodeIndex = Object.fromEntries(GRAPH.nodes.map(n => [n.id, n]));
network.on("click", (params) => {
  if (params.nodes.length === 0) { detailsEl.style.display = "none"; return; }
  const id = params.nodes[0]; const n = nodeIndex[id]; if (!n) return;
  const upstream = GRAPH.edges.filter(e => e.to === id).map(e => e.from);
  const downstream = GRAPH.edges.filter(e => e.from === id).map(e => e.to);
  detailsEl.innerHTML = `
    <h3>${n.id}</h3>
    <div class="field"><span class="field-key">layer:</span> <code>${n.category}</code></div>
    ${n.fqn ? `<div class="field"><span class="field-key">fqn:</span> <code>${n.fqn}</code></div>` : ""}
    ${n.materialized ? `<div class="field"><span class="field-key">materialized:</span> ${n.materialized}</div>` : ""}
    ${n.warehouse ? `<div class="field"><span class="field-key">warehouse:</span> <code>${n.warehouse}</code></div>` : ""}
    ${n.path ? `<div class="field"><span class="field-key">path:</span> <code>${n.path}</code></div>` : ""}
    ${n.external ? `<div class="field" style="color:#dc2626"><i>external (out of scope)</i></div>` : ""}
    <div class="field"><span class="field-key">upstream (${upstream.length}):</span>
      <div style="margin-left:8px">${upstream.map(u => `<code>${u}</code>`).join("<br>") || "<i>none</i>"}</div></div>
    <div class="field"><span class="field-key">downstream (${downstream.length}):</span>
      <div style="margin-left:8px">${downstream.map(d => `<code>${d}</code>`).join("<br>") || "<i>none</i>"}</div></div>`;
  detailsEl.style.display = "block";
});
network.once("afterDrawing", () => network.fit());
</script>
</body>
</html>
"""


def build_html(graph: dict) -> str:
    def vis_node(n):
        cat = n.get("category", "raw_sources")
        style = CAT_STYLE.get(cat, CAT_STYLE["raw_sources"])
        is_ext = n.get("external", False)
        return {
            "id": n["id"], "label": n["id"],
            "color": {"background": ("#f3f4f6" if is_ext else style["color"]),
                       "border": style["color"]},
            "font": {"color": (style["color"] if is_ext else "#ffffff"),
                      "size": 11, "face": "monospace"},
            "shape": "box", "borderWidth": 2,
            "level": style["level"], "group": cat,
        }

    vis_nodes = [vis_node(n) for n in graph["nodes"]]
    vis_edges = [{
        "from": e["from"], "to": e["to"], "arrows": "to",
        "color": {"color": "#cbd5e1", "highlight": "#0f172a"},
        "smooth": {"type": "cubicBezier", "forceDirection": "horizontal", "roundness": 0.3},
        "dashes": (e["kind"] == "source"),
    } for e in graph["edges"]]

    legend = "".join(
        f'<label class="legend-item"><input type="checkbox" class="cat-toggle" data-cat="{cat}" checked>'
        f'<span class="swatch" style="background:{s["color"]}"></span>'
        f'<span class="legend-label">{s["group"]}</span></label>'
        for cat, s in CAT_STYLE.items()
    )
    return (HTML_TEMPLATE
        .replace("__NODE_COUNT__", str(graph["node_count"]))
        .replace("__EDGE_COUNT__", str(graph["edge_count"]))
        .replace("__DATE__", graph["generated_at"])
        .replace("__LEGEND__", legend)
        .replace("__GRAPH__", json.dumps(graph))
        .replace("__NODES__", json.dumps(vis_nodes))
        .replace("__EDGES__", json.dumps(vis_edges)))


def main(argv: list[str]) -> int:
    here = os.path.dirname(os.path.abspath(__file__))
    project_root = os.path.abspath(os.path.join(here, "..", "..", ".."))
    graph = build_graph(project_root)
    json_path = os.path.join(here, "evm_metrics_data_flow.json")
    html_path = os.path.join(here, "evm_metrics_data_flow.html")
    with open(json_path, "w") as f:
        json.dump(graph, f, indent=2)
    with open(html_path, "w") as f:
        f.write(build_html(graph))
    print(f"wrote {json_path}: {graph['node_count']} nodes, {graph['edge_count']} edges")
    print(f"wrote {html_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
