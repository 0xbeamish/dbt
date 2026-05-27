---
title: EVM Metrics Data Flow — Artifacts
description: Machine-readable JSON + interactive HTML viewer of the EVM metrics + Quality Hub data flow. Regenerated from the dbt source via generate.py.
audience: Engineers navigating the metrics system, tooling that needs a programmatic lineage view, analysts answering "what feeds X?" / "what does Y feed?".
last_updated: 2026-05-26
---

# EVM Metrics Data Flow — Artifacts

Two artifacts, both regenerated from the dbt source:

| File | Purpose |
|---|---|
| [`evm_metrics_data_flow.json`](evm_metrics_data_flow.json) | Machine-readable nodes + edges. Stable schema (see `version`). Use this from scripts, notebooks, or other tooling. |
| [`evm_metrics_data_flow.html`](evm_metrics_data_flow.html) | Interactive viewer. Open directly in a browser — no build, no server. Search, layer toggles, click for upstream/downstream + FQN + warehouse. |
| [`generate.py`](generate.py) | Regenerator. Run from `nextgen_dbt/`: `python3 documentation/metrics/data_flow/generate.py`. |

## Scope

Walks three model trees:

- `models/core/evm/` — unified facts (`fact_evm_decoded_events`, `fact_evm_token_transfers`, …) and the views layered on top (`vw_evm_token_transfers_labeled`, `vw_evm_token_transfers_enriched`, …).
- `models/metrics/evm/` — daily/weekly/monthly cubes (`agg_daily_evm_token_*`, weekly + monthly rollups), breakdown views, and the legacy `vw_evm_p2p_transfer_metrics` scaffolding.
- `models/quality_hub/` — canonical observations, semantic config, reported source tables, and derived pairwise/grid views.

Out-of-scope dependencies (per-chain Gold models like `gold_ethereum_events`, dim tables, pricing views, `LEGACY_PROD.*` sources) appear as **external nodes** so the boundary of "things this graph covers" is explicit, not implicit.

## JSON schema

Top-level shape (stable as of `version: 1.0.0`):

```jsonc
{
  "version": "1.0.0",
  "generated_at": "2026-05-20",
  "scope": { "project": "nextgen_dbt", "vm": "evm", "directories": [...], "note": "..." },
  "layers": [{ "id": "cube_daily", "label": "Daily metrics cubes (METRICS.EVM)" }, ...],
  "node_count": 78,
  "edge_count": 138,
  "nodes": [
    {
      "id": "agg_daily_evm_transfer_metrics_chain_contract_transfer_type",        // unique key
      "label": "agg_daily_evm_transfer_metrics_chain_contract_transfer_type",
      "category": "cube_daily",                            // one of `layers[].id`
      "path": "models/metrics/evm/cubes/...sql",           // repo-relative
      "refs": ["vw_evm_token_transfers_labeled", ...],     // dbt ref() targets
      "sources": [],                                       // dbt source() targets, as "src.tbl"
      "materialized": "incremental",
      "warehouse": "NEXTGEN_EVM_LARGE",
      "fqn": "METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type"    // Snowflake FQN (if database+schema+alias set)
    },
    {
      "id": "gold_ethereum_events",
      "category": "raw_sources",
      "external": true,                                    // out-of-scope upstream
      "kind": "gold_chain"                                 // gold_chain | dim | pricing | legacy | source | other
    }
  ],
  "edges": [
    { "from": "vw_evm_token_transfers_labeled", "to": "agg_daily_evm_transfer_metrics_chain_contract_transfer_type", "kind": "ref" },
    { "from": "LEGACY_PROD.fact_ethereum_stablecoin_metrics_all", "to": "agg_quality_hub_metric_observations", "kind": "source" }
  ]
}
```

### Node categories (layers)

| Category | What it covers |
|---|---|
| `raw_sources` | External (gold per-chain facts, dim tables, pricing views, `LEGACY_PROD.*` legacy sources). |
| `core_fact_base` | EVM core base facts (e.g., `eoa_addresses`). |
| `core_fact_derived` | EVM derived facts (`fact_evm_decoded_events`, `fact_evm_token_transfers`, `fact_evm_native_transfers`, `fact_evm_address_balances`, `fact_evm_transfers`, …). |
| `core_view` | EVM views (`vw_evm_token_transfers_labeled`, `vw_evm_token_transfers_enriched`, `vw_evm_decoded_events_current`, `vw_evm_decoded_events_as_of`, etc.). |
| `metrics_view` | `vw_evm_p2p_transfer_metrics` (migration-scaffolding view). |
| `metrics_breakdown` | `vw_evm_token_breakdown_*` views (chain / symbol / category / application / transfer-type). |
| `cube_daily` / `cube_weekly` / `cube_monthly` | Materialized cubes in `METRICS.EVM.*`. |
| `qh_semantic` | Quality Hub semantic config (`dim_quality_hub_metric_series`). |
| `qh_source_table` | Reported source tables consumed by the canonical adapter. |
| `qh_comparison_agg` | Canonical Quality Hub observation table. |
| `qh_comparison_view` | Derived pairwise/grid views over canonical observations. |

### Edge kinds

| `kind` | Semantics |
|---|---|
| `ref` | `dbt ref()` (in-project dependency). Solid line in the HTML viewer. |
| `source` | `dbt source()` (external/legacy). Dashed line. |

## HTML viewer features

- **Hierarchical layout** (LR): upstream on the left, terminal sinks on the right.
- **Search**: filter the graph by node name substring.
- **Layer toggles**: hide entire categories (e.g., hide weekly/monthly to see only daily).
- **Click a node**: get the node's layer, FQN, materialization, warehouse, repo path, plus an explicit list of upstream and downstream nodes.
- **Self-contained**: opens directly from disk; only external dep is `vis-network` via CDN.

## Regeneration

```bash
cd nextgen_dbt
python3 documentation/metrics/data_flow/generate.py
```

The script is dbt-aware in a lightweight way: it parses `ref()`, `source()`, and the canonical config keys (`alias`, `database`, `schema`, `materialized`, `snowflake_warehouse`) directly from the model files. It does **not** require a compiled `manifest.json`, so it works without `dbt deps` / `dbt parse`.

Trade-off: it sees only what's lexically in the file. Macros that wrap `ref()` would be missed — none exist in the current scope, but if any are added later, extend the regex in `generate.py`.

## Companions

- `quality_hub_input_inventory.md` — narrative inventory of the QH stack with consolidated tables.
- `quality_hub_failure_stack_flavors.md` — failure-pattern categorization.
- `flavors/filtered.md` — column flavor (`_observed` + `_filtered`) specification for the cubes.
- `pipeline_arms.md` — legacy arm filter inventory + nextgen-flavor mapping.

The data-flow artifacts are the **structural** view (who refs whom). The narrative docs are the **semantic** view (what the columns mean, why filters differ, where parity breaks). They complement each other — start with the diagram to navigate, drop into the narrative docs for the why.
