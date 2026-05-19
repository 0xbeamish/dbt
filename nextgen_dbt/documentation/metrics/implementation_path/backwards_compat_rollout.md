> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications. **Phase-gate note:** the Phase 1/2 sequencing described in this doc is parity-audit scope. Production-cube flavor design (`_raw` + `_scrubbed`) has its own independent sequencing tracked in `../flavors/migration_from_legacy.md`.

---

# Backwards-compat + rollout shape

**Purpose:** how Phase 1 (ETH-only) ships safely, and how Phase 2 (other chains) auto-expands.

**Source:** Samir Lens 4 — implementation lens findings on parity-cube rollout sequencing.

---

## §1 — Phase 1 ETH-only — organic via `metrics_enabled_chains()`

ETH-only scope is enforced by the existing rollout gate from PR #4503:

```jinja
-- nextgen_dbt/macros/config/evm_chains_config.sql:metrics_enabled_chains
{% macro metrics_enabled_chains() %}
 {{ return(['ethereum']) }}
{% endmacro %}
```

Consumer pattern at the top of each parity + production cube (e.g., [`../../../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql) lines 8-11):

```jinja
{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
 {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}
```

When the parity cube materializes, the gate restricts `only_run_chains = ['ethereum']` (runtime var wins if non-empty, otherwise macro default). The cube's `vw_evm_token_transfers_labeled` SELECT is filtered to ethereum-only via `build_chain_in_clause(only_run_chains)`. **Non-ETH rows simply don't materialize** — they're not in the cube to be wrong.

### Implication for the Phase 2 fold-in

The Lens 4 add-on case expression in `legacy_all_filter.sql` is **chain-agnostic** — it fires on any row where `is_from/to_reserve_address` is TRUE. **No hardcoded chain predicate needed.** ETH-only scope is enforced by the gate, not by the macro.

If Option X Part 1 ships `contract_type='premint'` rows for ETH only (initial scope), the flag flips TRUE only for ETH rows. Other chains stay at FALSE because they have no premint rows in the dim. Zero behavior change on non-ETH parity cubes.

---

## §2 — Phase 2 — multi-chain expansion is organic

When Phase 2 lifts the ETH-only restriction:

1. **`metrics_enabled_chains()` gate flip** — add the new chain to the macro:
 ```jinja
 {% macro metrics_enabled_chains() %}
 {{ return(['ethereum', 'arbitrum']) }}
 {% endmacro %}
 ```
2. **Seed-CSV additions** — port legacy `fact_arbitrum_stablecoin_bridge_addresses` entries into `protocol_contracts_seed.csv` with appropriate `contract_type`.
3. **Auto-backfill** via the existing `apply_metrics_chain_presence_detection` macro — auto-detects the newly-enabled chain on the parity cube's first run after the gate flip and appends it to `fully_backfill_chains` for full-history materialization.

**No `legacy_all_filter` change required for Phase 2.** The Lens 4 add-on is chain-agnostic. The gate macro is the only knob.

---

## §3 — Per-chain dispatch — Path M / F / H

Legacy per-chain dispatch in `agg_chain_stablecoin_transfers` is NOT uniform:

| Chain | Premint dim used? | Bridge dim used? |
|-------|-------------------|------------------|
| ethereum | ✅ | ❌ (declared dep but unused in ETH branch) |
| tron | ✅ | ✅ (both as `is_bridge_mint` / `is_bridge_burn`) |
| arbitrum | ❌ (not in macro elif for premint) | ✅ |
| sei | ❌ (premint dim exists but not in labels-macro elif — bug #4569) |
| avalanche | ✅ in transfers-macro but NOT in labels-macro (bug #4568) |
| polygon | ✅ in transfers-macro but NOT in labels-macro (dormant) |

Three fork paths:

| Path | Parity cube behavior | Trade-off |
|------|---------------------|-----------|
| **M (mirror verbatim)** | Replicate legacy's per-chain dispatch quirks. Parity ≈ legacy on all chains. | Pros: ratifies parity-verbatim. Cons: parity inherits ~$3.75B + $6.88B/month fake numbers. |
| **F (fix at fold-in)** | Use uniform premint+bridge classification across all chains. Parity DIVERGES from legacy by ~-$3.75B supply, ~-$6.88B/month transfer volume. | Pros: parity is correct. Cons: requires re-ratify. |
| **H (hybrid, sequenced)** | File legacy bugs (done), mirror verbatim in parity for seed fold-in, divergence narrows as legacy fixes land. | Pros: clean separation. Cons: temporary period where both surfaces carry the bug. |

The Lens 4 add-on in [`minimal_parity_cube_fix.md`](minimal_parity_cube_fix.md) §2 (case expression on `is_from/to_reserve_address`) does NOT differentiate by chain. **That implicitly chooses Path F** if shipped as-is.

**For ETH-only Phase 1**, the chain-uniformity question is moot — only ETH rows materialize. Path M/F/H decision becomes load-bearing when Phase 2 expands.

---

## §4 — Var-gate: NO

The Phase 2 fold-in does NOT need a `var('enable_legacy_premint_methodology', true)` runtime toggle. Reasons:

- Chris's ratify is the gate — no need for a runtime toggle on top of a methodology decision.
- The hardcoded `metrics_enabled_chains()` IS the gate. Adding a second var doubles the surface for no operational benefit.
- Future code has to remember to flip the var for new chains. The macro-based gate is simpler.

If Bolton or Joanna prefer a var-gate for caution, it's a 2-line addition. Defer to consensus.

---

## §5 — Backwards-compat — no schema break

The fix is purely additive:

- **Schema:** no new columns added to parity cube; no column types changed.
- **Cube row count:** stays the same on non-ETH chains; on ETH, premint rows still exist in the cube but with `amount_usd_legacy = 0`, then filtered out by `where amount_usd_legacy > 0`. Net effect: cube DROPS the premint rows on ETH (consistent with legacy's `where transfer_volume > 0` filter).
- **Comparison views downstream:** unchanged. They still filter `labeled_transfer_type NOT IN ('mint','burn')` — premint rows would have been labeled `contract_to_wallet` / `wallet_to_contract`, so the comparison-view filter didn't catch them anyway. The cube-layer drop is what closes the loop.

Existing analyst queries against the parity cube continue to work; their sums just drop the ETH premint rows that shouldn't have been counted in the first place.

---

## §6 — Materialization-guard interaction (Bolton Lens 2)

Bolton's lens flagged a materialization-guard concern about parity cube re-materialization on schema change. The Phase 2 fix is NOT a schema change — only value semantics shift. So:

- `on_schema_change="append_new_columns"` config on the parity cube is non-load-bearing here.
- `protect_from_full_refresh` tag stays on; we don't `--full-refresh` for this fix.
- The 7-day lookback rewrites recent rows; historical residue closes via Peter's Step 5 ETH parity-cube rebuild (timing alignment in [`sequencing.md`](sequencing.md) §3).

**No materialization-guard escalation needed.** The fix lands within the existing incremental delete+insert envelope.

---

## Cross-references

- [`minimal_parity_cube_fix.md`](minimal_parity_cube_fix.md) — the parity-cube change
- [`source_data_ingestion.md`](source_data_ingestion.md) — seed-CSV maintenance
- [`cross_fleet_sync.md`](cross_fleet_sync.md) — PR sequencing across fleets
- [`sequencing.md`](sequencing.md) — timing with R5 + Peter's Step 5
- [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md) — per-chain premint/bridge inventory
- [`../synthesis/open_questions.md`](../synthesis/open_questions.md) — Path M/F/H ratify call from Lens 1
