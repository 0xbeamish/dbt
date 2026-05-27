# Phase 3 — Option B two-filter anti-join derivation

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4804
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 2 export + operator step](2026-05-19-phase2-export-and-operator-step.md), [Phase 4 NEARVM extension](2026-05-19-phase4-nearvm-extension.md), [Path A regen sequencing](2026-05-19-path-a-regen-sequencing.md)

## Decision

Rewrite the `is_circulating_for_this_token` flag (and the from/to / supply-impact
analogs on token-transfer-grain views) from the legacy single-parent CASE-WHEN
derivation to a **per-flavor `NOT EXISTS` anti-join** against the
`gold_protocol_contracts_token_relationships` crosswalk dim.

**Anti-join shape: Option B two-filter defense-in-depth.** The exclusion subquery
requires BOTH:

1. `pc.contract_type IN scrubbed_exclusion_contract_types()` — `('treasury', 'bridge',
   'peg_stability_mechanism', 'premint', 'wrapper')`.
2. `pctr.relationship_type IN scrubbed_exclusion_relationship_types()` —
   `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')`.

Either filter alone is sufficient at v1 (the crosswalk's `relationship_type` set is a
near-perfect subset of the `contract_type` set under current data), but requiring both
hardens against future drift in either dimension.

**Scope — 6 enriched views migrated** (per Samir's Dagster pre-scope §1):

| VM | View | Derivation surface |
|---|---|---|
| EVM | `vw_evm_address_balances_enriched` | `is_circulating_for_this_token` — full flavored shape |
| EVM | `vw_evm_token_transfers_enriched` | `is_from/to_address_circulating` + `is_supply_increase_release` / `is_supply_decrease_deposit` |
| MoveVM | `vw_movevm_address_balances_enriched` | `is_reserve_for_this_token` |
| MoveVM | `vw_movevm_token_transfers_enriched` | `is_from/to_reserve_address` + supply-impact flags |
| TVM | `vw_tvm_address_balances_enriched` | `is_reserve_for_this_token` |
| TVM | `vw_tvm_token_transfers_enriched` | `is_from/to_reserve_address` + supply-impact flags |

SVM / NEARVM / XRPL stablecoin enriched views use a simpler `contract_type IN (...)`
filter without ever reaching for `parent_contract_address` — unaffected by the Phase 3
rewrite. Migration of those views to the crosswalk pattern is Phase 4 scope; NEARVM
landed first in PR #4813.

**EVM address balances — full flavored shape:**

Per design §7.3, `vw_evm_address_balances_enriched` emits four columns:

- `is_circulating_for_this_token__scrubbed` — NOT EXISTS anti-join (the new derivation).
- `is_circulating_for_this_token__all` — constant `TRUE` (empty exclusion-set; anti-join
  short-circuits).
- `is_circulating_for_this_token` — backwards-compat bare alias = `__scrubbed` (§5.A).
  Drops in Phase 5.
- `is_circulating_for_this_token_legacy` — TEMPORARY parallel column using the OLD
  single-parent CASE-WHEN; preserved for the Phase 3 soak-window row-level identity
  check. Drops in Phase 5.

**Token-transfer views — single column per flag** (no flavor split). Transfer-grain
cubes do NOT apply Fork F via `is_circulating_for_this_token` per design §5, so the
from/to / supply-impact flags on token-transfer-side views are rewritten with the
anti-join but stay single-column (semantically equivalent to `_scrubbed`). Per-VM
`contract_type` IN-lists preserved verbatim from legacy behavior:

- EVM: `('treasury', 'bridge', 'peg_stability_mechanism', 'premint', 'wrapper')`
- MoveVM: `('treasury', 'bridge')`
- TVM: `('treasury', 'bridge', 'premint')`

**`transfer_classification` deferred to Phase 5** — continues using legacy single-parent
`parent_contract_address` predicate. Migrates alongside the column retirement. Keeps
Phase 3 scope tight on boolean Fork-F flags and avoids unrelated label semantic changes.

## Rationale

**Per-flavor flag emission via paired suffixed columns.** Two columns
(`__scrubbed`, `__all`) instead of one wide-cube CASE-WHEN means downstream consumers
select the flag they need without runtime conditionals. Drop-in replacement for the
legacy single-column flag once Phase 5 retires the bare alias.

**Option B two-filter defense-in-depth.** Requiring both filters (`contract_type`
membership AND `relationship_type` membership) hardens against either dim drifting:

- If a row appears in `gold_protocol_contracts` with a new `contract_type` not in the
  scrubbed set, the crosswalk's `relationship_type` filter still excludes correctly.
- If a row appears in the crosswalk with a new `relationship_type` not in the scrubbed
  set, the parent dim's `contract_type` filter still excludes correctly.
- Future enum additions can be evaluated independently per layer.

**`NOT EXISTS` over `LEFT JOIN ... IS NULL`.** Snowflake's query planner produces the
same plan shape for both (`LeftOuterJoin + 2× Aggregate` with `SYSTEM$DISTINCT_ID()`
GROUP BY — per Slydell EXPLAIN audit); `NOT EXISTS` reads more naturally and survives
SQL-level refactoring without semantic shifts.

**Temporary `_legacy` parallel column.** Preserving the OLD derivation alongside the
new one for the soak window lets Joanna's row-level identity verification run as a
post-merge regression check (`EXCEPT` both directions) rather than requiring a pre-merge
snapshot comparison.

## Alternatives considered

- **Single anti-join filter — `relationship_type` only.** Rejected — loses the
  defense-in-depth on `contract_type` enum drift. The macro-resolved IN-list is a
  one-line addition.
- **Single anti-join filter — `contract_type` only.** Rejected — would inherit the
  legacy CASE-WHEN's blast radius across the whole `contract_type` enum, defeating the
  point of the junction-table refactor (which exists specifically so the
  `relationship_type` enum can be governed independently).
- **`HashJoin [ANTI]` direct anti-join.** Snowflake's planner does not produce this
  shape for `NOT EXISTS`; it produces `LeftOuterJoin + 2× Aggregate` regardless of
  CTE / direct-table / temporal shape — corrected in the design doc §4.B + §8 Q11
  language at this PR.

## Implementation

- **2 new macros** co-located with `legacy_all_filter.sql` under `macros/comparison/`:
  - `scrubbed_exclusion_contract_types()` → `('treasury', 'bridge',
    'peg_stability_mechanism', 'premint', 'wrapper')`
  - `scrubbed_exclusion_relationship_types()` → `('token_issuer_held',
    'token_bridge_lock', 'token_wrap_mint')`
- **6 enriched views** rewritten with anti-join derivation. `transfer_classification`
  predicate unchanged (defers to Phase 5).
- **Wide cubes** (`agg_daily_evm_token_supply` and friends): original 2026-05-19
  rollout assumption was that suffixed columns would start landing on the next
  incremental via ~~`on_schema_change=append_new_columns`~~. **2026-05-26
  implementation update:** metrics incrementals use `on_schema_change=fail`, so
  deployments must full-refresh or bounded-backfill the affected cube family instead
  of relying on silent column append.

**Post-merge backfill bundled** (per Samir's Dagster pre-scope §3). Original
2026-05-19 rollout assumption: ~~new flag columns land via
`on_schema_change=append_new_columns`, but only the 3-day lookback window populates
them with values.~~ **2026-05-26 implementation update:** new flag columns are
schema-contract changes. The 90-day QH comparison-view window would otherwise render
~92% NULL for ~90 days. Backfill widens `lookback_days=95` on the 4 wide cubes +
downstream propagation + `agg_quality_hub_summary` refresh, ~15-25 min wall-time on 2XL.

**Slydell EXPLAIN audit verdict: SHIP AS-IS.** Anti-join compiles to `LeftOuterJoin +
2× Aggregate` (not `NestedLoop`); +0.07% scan delta (~252 KB extra PROTOCOL_CONTRACTS
scan); +3-6s + ~0.006 credits per incremental at 2XL; +1-2 credits one-time at 4XL
full-refresh.

**Joanna §5 verification report** ran post-merge — pass criterion: strict zero
unexpected divergence over 10 ETH stablecoins × 30-day window. Expected divergences:
multi-bridge `now_excluded` (Polygon Matic Bridge DAI ~763M correctly excluded under
the crosswalk's multi-token shape) + `token_collateral_circulating` `now_included`
(MakerDAO USDC PSM ~4.02B correctly flipped from excluded to circulating).

## Notes / Caveats

- **`destination_chain='unknown'` sentinel** is the established multi-source-bridge
  convention across the seed; downstream consumers do not filter on it. Bronze
  LEFT JOIN to `gold_chains_metadata` produces `destination_chain_id=NULL` for sentinel
  rows by design.
- **Cross-VM scheduling implicit ordering** — `daily_nextgen_protocol_contracts_job`
  cron `10 3 * * *`; per-VM jobs run later in the morning. Crosswalk materializes
  before any consumer reads it by construction (cron-time-based, not explicit `deps=`).
  Flag for explicit-deps promotion if Phase 4 surfaces scheduling pressure.
- **F4 follow-up — `update_metadata_recency` watermark.** Supply cubes' post-hook tracks
  `'stablecoin_contracts'` watermark; crosswalk-only changes (no concurrent dim row
  update) may not trigger detection. Tracked as Phase 4 readiness item.
- **Correlated-subquery dedup follow-up filed** (PR-time GH issue) — 12 subqueries
  across `vw_evm_token_transfers_enriched` + `vw_evm_address_balances_enriched`
  could be CTE-deduped. Medium priority; natural fold-in moment is XRPL Phase 4 PR.
