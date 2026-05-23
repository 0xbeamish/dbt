---
title: Metrics tables overview
description: Per-cube reference for the EVM metrics-mart cube family — alias, FQN, grain, output measures, consumers. Companion to the naming + grain conventions decision doc.
audience: analytics engineers, analysts onboarding to the cubes, anyone reading or extending the metrics-mart layer
last_updated: 2026-05-22
---

# Metrics tables overview

Per-cube reference for the EVM metrics-mart family. Companion to [`decisions/metrics_naming_and_grain_conventions.md`](decisions/metrics_naming_and_grain_conventions.md) — read that first for the naming pattern, dim-slot + grain-slot vocabulary, and the asset_class verdict.

This doc enumerates **what cubes exist**, their **grain**, **output measures**, and **downstream consumers**. The convention doc is normative (rules); this doc is descriptive (state).

---

## Symmetry diagram — Token family vs Protocol family

The EVM metrics-mart cubes decompose along two parallel axes plus three special-purpose families. Each cell is a `<dim>_metrics_<grain>` cube; the 14 cells correspond 1-to-1 with the 14-row application table below.

```
                       chain-rolled                    chainless cross-chain
                       ────────────────                ─────────────────────

  TOKEN family         chain                           symbol
  (token = contract)   chain_contract                  symbol_transfer_type
                       chain_contract_transfer_type
                       chain_contract_address_transfer_type
                                                       (chainless contract-
                                                        grain; chain disambig
                                                        via contract_address)

  PROTOCOL family      chain_protocol                  protocol
  (= artemis-canonical chain_protocol_transfer_type    protocol_transfer_type
   entity)                                             (chainless cross-chain
                                                        rollup; nextgen-only
                                                        on the ttype variant)

  CHAIN family         chain_asset_class                              —
  (asset_class kept)   chain_asset_class_transfer_type

  SUPPLY family        chain_contract                  —
  (supply dim slot)    chain_asset_class

  FEES family          chain_asset_class                              —
  (fees dim slot)
```

The asset_class column appears in the cube NAME only on the chain family (cubes where asset_class IS a grain key — multiple asset_classes per row). Token-family + Protocol-family cubes drop asset_class entirely; downstream consumers join `gold_protocol_contracts` for that classification.

Holders are emitted as columns on the supply cubes — no separate `holders` dim family today.

---

## Application table — 14 daily cubes

All cubes ship in `METRICS.EVM` schema with materialization `incremental` (delete+insert). Display labels (`chain`, `token_symbol`, `protocol_code`, `protocol_name`) ride along as side-emit columns next to grain keys per Chris ratify (display columns not in metric_hash; SCD2 drift accepted at the catalog layer).

| # | dbt model name | alias | grain keys | family | output measures | downstream consumers |
|---|---|---|---|---|---|---|
| 1 | `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` | `daily_transfer_metrics_chain_contract_transfer_type` | chain, contract, transfer_type | TOKEN (SSOT) | transfer_volume_usd_{raw,scrubbed} + _native; transfer_count_{raw,scrubbed}; unique_{senders,receivers,transactions}_{raw,scrubbed}; mint/burn/release/deposit_volume_usd_{raw,scrubbed} + _native | 3 breakdown views + 2 QH views (transfer_volume_all, transfer_count) + 1 migration_validation + weekly/monthly rollups |
| 2 | `agg_daily_evm_transfer_metrics_chain_asset_class` | `daily_transfer_metrics_chain_asset_class` | chain, asset_class | CHAIN | transfer_volume_usd_{raw,scrubbed}; transfer_count_{raw,scrubbed}; unique_{senders,receivers,transactions}_{raw,scrubbed}; mint/burn/release/deposit_volume_usd | `agg_comparison_chain_date` SSOT + rollups |
| 3 | `agg_daily_evm_transfer_metrics_chain_contract` | `daily_transfer_metrics_chain_contract` | chain, contract | TOKEN | transfer_volume_usd_{raw,scrubbed}; transfer_volume_native; transfer_count_{raw,scrubbed}; unique_{senders}_{raw,scrubbed}; unique_{transactions,receivers}; mint/burn/release/deposit_volume_usd + _native | 3 QH chain×contract views + rollups |
| 4 | `agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type` | `daily_transfer_metrics_chain_asset_class_transfer_type` | chain, asset_class, transfer_type | CHAIN | same shape as #2 + transfer_type in grain | 3 QH chain×transfer_type views + rollups |
| 5 | `agg_daily_evm_transfer_metrics_symbol` | `daily_transfer_metrics_symbol` | symbol (chainless) | TOKEN | same shape as #3 minus native on aggregates that mix denominations | 3 QH symbol views + rollups |
| 6 | `agg_daily_evm_transfer_metrics_symbol_transfer_type` | `daily_transfer_metrics_symbol_transfer_type` | symbol, transfer_type (chainless) | TOKEN | same as #5 + transfer_type in grain | weekly/monthly rollups only (diagnostic-only — no QH views) |
| 7 | `agg_daily_evm_transfer_metrics_chain_protocol_transfer_type` | `daily_transfer_metrics_chain_protocol_transfer_type` | chain, protocol, transfer_type | PROTOCOL | transfer_volume_usd_{raw,scrubbed} + _native; transfer_count_{raw,scrubbed}; unique_senders_{raw,scrubbed}; unique_{receivers,transactions}; mint/burn/release/deposit_volume_usd + _native | 2 QH by_protocol views (transfer_volume, transfer_count); DAU view reads #10 |
| 8 | `agg_daily_evm_supply_metrics_chain_contract` | `daily_supply_metrics_chain_contract` | chain, contract | SUPPLY | total_supply_{usd,native}; total_holders; {bridged, treasury, premint, peg_stability, wrap_mint}_supply_{usd,native} + _holders | QH supply + tokenholder_count views |
| 9 | `agg_daily_evm_supply_metrics_chain_asset_class` | `daily_supply_metrics_chain_asset_class` | chain, asset_class | SUPPLY | same component-enumeration shape as #8 minus native (chain-grain mixes denominations) | `agg_comparison_chain_date` SSOT |
| 10 | `agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type` | `daily_transfer_metrics_chain_contract_address_transfer_type` | chain, contract, address, transfer_type | TOKEN | transfer_volume_usd + _native; transfer_count; unique_recipients (bare per I6 — no flavor pair at per-sender grain) | QH DAU + dau_by_protocol views |
| 11 | `agg_daily_evm_fees_metrics_chain_asset_class` | `daily_fees_metrics_chain_asset_class` | chain, asset_class | FEES | fees_{usd,native}; {avg,median}_fee_{usd,native} (bare — no flavor pair; fees are single-arm) | none in `models/` (orphan-or-direct-frontend consumer; investigate) |
| 12 | `agg_daily_evm_transfer_metrics_chain_protocol` | `daily_transfer_metrics_chain_protocol` | chain, protocol | PROTOCOL | transfer_volume_usd_{raw,scrubbed}; transfer_count_{raw,scrubbed}; unique_senders_{raw,scrubbed}; unique_{receivers,transactions}; mint/burn/release/deposit_volume_usd | (Phase 5 new — Joanna authors comparison views) |
| 13 | `agg_daily_evm_transfer_metrics_protocol` | `daily_transfer_metrics_protocol` | protocol (chainless) | PROTOCOL | same as #12 | (Phase 5 new — Joanna authors comparison views) |
| 14 | `agg_daily_evm_transfer_metrics_protocol_transfer_type` | `daily_transfer_metrics_protocol_transfer_type` | protocol, transfer_type (chainless) | PROTOCOL | same as #12 + transfer_type in grain; `_scrubbed` filter is `amount_usd_legacy > 0` ONLY (no mint/burn carve-out since transfer_type IS in grain) | (Phase 5 new — nextgen-only; no legacy mirror; Joanna authors comparison views) |

**Common trailing columns** (every cube): `metric_hash`, `value_hash`, `computed_at`, `data_through_date`, `last_loaded_at`, `is_backfill_in_progress`.

---

## Dormant rollups (weekly + monthly)

Every daily transfer-family cube ships matching weekly + monthly rollup siblings at `enabled=false` per the Phase 1.9 enable-PR convention. Same shape, `<cadence>` swapped, `block_date` → `week_start_date` / `month_start_date`, lookback widened to 49 days (weekly) / 92 days (monthly).

| Daily | Weekly | Monthly |
|---|---|---|
| `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` | `agg_weekly_*` (same suffix) | `agg_monthly_*` (same suffix) |
| `agg_daily_evm_transfer_metrics_chain_asset_class` | ✓ | ✓ |
| `agg_daily_evm_transfer_metrics_chain_contract` | ✓ | ✓ |
| `agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type` | ✓ | ✓ |
| `agg_daily_evm_transfer_metrics_symbol` | ✓ | ✓ |
| `agg_daily_evm_transfer_metrics_symbol_transfer_type` | ✓ | ✓ |
| `agg_daily_evm_transfer_metrics_chain_protocol` | ✓ (Phase 5 new) | ✓ (Phase 5 new) |
| `agg_daily_evm_transfer_metrics_protocol` | ✓ (Phase 5 new) | ✓ (Phase 5 new) |
| `agg_daily_evm_transfer_metrics_protocol_transfer_type` | ✓ (Phase 5 new) | ✓ (Phase 5 new) |
| `agg_daily_evm_transfer_metrics_chain_protocol_transfer_type` | ✓ (Phase 5 new — was missing pre-Phase-5) | ✓ (Phase 5 new) |

Supply + fees cubes (#8, #9, #11) do not have weekly/monthly rollup siblings — point-in-time snapshot semantic (supply) and dim-derived chain aggregate (fees) don't accumulate additively the way transfer-family metrics do.

The dormant rollups read from the daily sibling for additive metrics (volume / count) and recompute distinct counts (senders / receivers) fresh from `vw_evm_token_transfers_labeled` at the rollup grain per §A5 — DIRECT from the labeled view, NOT derivation from address-grain. Avoids the sum-of-distinct double-count that averaging across days would produce.

---

## Conventions summary

See [`decisions/metrics_naming_and_grain_conventions.md`](decisions/metrics_naming_and_grain_conventions.md) for the normative spec. One-paragraph recap:

- Naming: `<cadence>_<dim>_metrics_<grain_keys>` (Snowflake alias) / `agg_<cadence>_evm_<dim>_metrics_<grain_keys>` (dbt model). `<cadence>` ∈ `{daily, weekly, monthly}`; `<dim>` ∈ `{transfer, supply, fees}`; `<grain_keys>` enumerated in canonical L-to-R order `chain → asset_class → symbol → protocol → contract → address → transfer_type`.
- Asset_class: DROPS from token-grain cubes (single source of truth = `gold_protocol_contracts`; contract → asset_class is 1:1). KEEPS on chain-grain cubes (multi-asset_class per row is a real partition).
- `_raw` / `_scrubbed` are column suffixes, NOT cube-name suffixes. Wide-cube design — both flavors in one row.
- Display labels (`chain`, `token_symbol`, `protocol_code`, `protocol_name`) ride along as side-emit columns; NOT in metric_hash.

---

## Cross-references

| Topic | Doc |
|---|---|
| **Convention spec (normative)** | [`decisions/metrics_naming_and_grain_conventions.md`](decisions/metrics_naming_and_grain_conventions.md) |
| **`_raw` / `_scrubbed` filter set + arm-mapping** | [`flavors/`](flavors/) |
| **Pipeline-arm decomposition** (legacy 3 arms ↔ nextgen 2 flavors) | [`pipeline_arms.md`](pipeline_arms.md) |
| **QH consumer surface** (per-file QH input inventory) | [`quality_hub_input_inventory.md`](quality_hub_input_inventory.md) |
| **Pricing waterfall semantics** (peg-currency guard, COALESCE-to-1) | [`legacy_methodology/pricing_waterfall.md`](legacy_methodology/pricing_waterfall.md) |
| **Reserve-address exclusion convention** | [`legacy_methodology/supply_zeroing.md`](legacy_methodology/supply_zeroing.md) |
| **`labeled_transfer_type` 14-value enum** | [`legacy_methodology/transfer_tagging.md`](legacy_methodology/transfer_tagging.md) |
| **Supply pipeline L0→L10 audit** | [`nextgen_architecture/supply_methodology_audit.md`](nextgen_architecture/supply_methodology_audit.md) |
| **Top-level index** | [`INDEX.md`](INDEX.md) |
| **Per-cube full-refresh runbook + lock-switch table** | `../../models/metrics/CLAUDE.md` |

---

## Operational notes

**Pre-Arbitrum priority gate**: No `--full-refresh` runs on these cubes until the naming refactor PR series lands. Steady-state daily incrementals continue; ad-hoc chain-wide rebuilds are deferred to the coordinated post-rename re-mat pass.

**Drift state pre-refactor**: 7 daily cubes had code-vs-deployed schema drift (renames + `_raw`/`_scrubbed` paired columns from PR series #4976 / #4989 / #4991 / #4995 / #4988 not yet materialized because `on_schema_change="append_new_columns"` doesn't handle renames). The rename refactor's natural full-refresh on every renamed cube absorbs this drift in one pass — no separate re-mat needed.

**Partial-chain run hazard on chainless protocol cubes (#13, #14)**: `only_run_chains` restricted to a subset produces INCOMPLETE cross-chain rollup in the lookback window. The cube's invariant ("each row = one protocol's full activity across all in-scope chains for that date") only holds when ALL enabled chains' data is staged. Full-refresh is the safe re-mat path for cross-chain shape correction.
