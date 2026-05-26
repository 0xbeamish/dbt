# EVM Facts Pipeline — Hardening + DRY Initiative

**Status:** Tracking. 7 child plans, all targeting the `fact_evm_events` → cubes data flow.

**Owner:** TBD (this initiative is **not for autonomous completion** — every child is human-implemented).

**Why now:** A 2026-05-22 architectural review of the flow `fact_evm_events` → `fact_evm_decoded_events` → `fact_evm_token_transfers` → `fact_evm_address_balances` → views → metrics cubes surfaced two classes of issue worth landing together:

1. **One real correctness gap.** Of the four facts in the chain, only `fact_evm_address_balances` has no mechanism to detect *upstream* changes — neither dim/SCD2 reclassifications nor `token_transfers` orphan deletions propagate. The supply cubes that read from it have the same gap one hop further.
2. **A lot of near-duplicated infrastructure.** The detection bridge / pred filter / CTE filter pattern is repeated across 4 sibling bridge macros, 12+ sibling filter macros, and inline detection blocks. The architecture is sound; the implementation has drifted toward copy-paste.

The goal is to land items 1 and 2 in a single coherent initiative. The new primitives extracted in items 3-7 are what items 1 and 2 build on, so the consolidation is on the critical path — not a follow-up.

---

## The pipeline being hardened

```
fact_evm_events  (UNION ALL of per-chain Gold via evm_chains_config)
   │ filters: build_chain_event_date_{cte,pred}_filter
   │ bridge:  _de_detected_events  (topic_zero, itc)
   │ detect:  chain presence + event SCD2 (gated, watermarked, output-hash suppressed)
   ▼
fact_evm_decoded_events  (pure decode artifact — no classifications)
   │ filters: build_chain_event_date_{cte,pred}_filter (shared macros)
   │ bridge:  _tt_detected_events  (topic_zero, itc)
   │ detect:  chain presence + event SCD2 + ORPHAN reclassifications
   │ post-hook: cleanup_orphan_token_transfers + _tt_pre_run_recency bridge
   ▼
fact_evm_token_transfers  (extracted + pricing materialized)
   │ filters: build_ab_{cte,pred}_filter
   │ bridge:  _ab_backfill_targets  (chain | contract | address)
   │ detect:  CHAIN PRESENCE ONLY — no dim/SCD2, no orphans, no watermark, no output-hash
   ▼
fact_evm_address_balances  (sparse running balance, FLOAT)
   │
   ├── vw_evm_address_balances_enriched     (decimals, pricing, protocol_contracts, 5 is_*_for_this_token flags)
   ├── vw_evm_address_balances_labeled      (+ legacy DIM_ALL_ADDRESSES_LABELED_GOLD, EOA flag)
   └── vw_evm_current_balances              (QUALIFY ROW_NUMBER() OVER block_date DESC)
   │
   ▼
agg_daily_evm_token_supply          }  bridge: _sc_detected_contracts (contract_address)
agg_daily_evm_token_supply_chain    }  detect: stablecoin SCD2 + apply_metrics_chain_presence_detection
agg_daily_evm_token_transfer_metrics
agg_daily_evm_token_address_metrics
... 11 daily cubes + 12 disabled weekly/monthly rollups
agg_comparison_chain_contract_date  (Quality Hub parity)
```

Reference: `nextgen_dbt/CLAUDE.md`, `nextgen_dbt/models/core/evm/CLAUDE.md`.

---

## Children

| # | Plan | File | Issue | Type | Depends on |
|---|------|------|-------|------|------------|
| 1 | `fact_evm_address_balances` upstream-change detection + watermark + orphan propagation | `2026-05-25-plan-01-address-balances-upstream-change-detection.md` | #5148 | Correctness | #5151 |
| 2 | Supply cubes detect `fact_evm_address_balances` changes | `2026-05-25-plan-02-supply-cubes-address-balances-change-detection.md` | #5149 | Correctness | #5148 |
| 3 | Extract `run_dim_detection` macro (consolidates inline decoded_events / token_transfers detection + `run_stablecoin_detection`) | `2026-05-25-plan-03-extract-run-dim-detection-macro.md` | #5150 | Refactor | — |
| 4 | New `run_upstream_change_detection` primitive (the macro #1 and #2 call) | `2026-05-25-plan-04-run-upstream-change-detection-primitive.md` | #5151 | New primitive | #5152 |
| 5 | Collapse 4 bridge macros into `create_session_bridge` | `2026-05-25-plan-05-collapse-bridge-macros.md` | #5152 | Refactor | — |
| 6 | Collapse 12+ filter macros into `build_incremental_filter` | `2026-05-25-plan-06-collapse-filter-macros.md` | #5153 | Refactor | #5152 (hard); #5148, #5149 (soft — see landing order) |
| 7 | Extract glue macros (`full_refresh_protected_lookback`, `emit_detection_summary`, `read_chain_var`, `bridge_subquery`) | `2026-05-25-plan-07-glue-macros.md` | #5159 | Refactor | — |

### Recommended landing order

```
#5 (bridge collapse)        #3 (dim detection extraction)        #7 (glue macros)
       │                              │                                  │
       ▼                              │                                  │
#4 (upstream change primitive) ───────┤                                  │
       │                              │                                  │
       ├──────────────┐               │                                  │
       ▼              ▼               │                                  │
#1 (AB hardening)   #2 (cubes hardening)                                 │
       │              │                                                  │
       │              │ ┌────────────────────────────────────────────────┘
       │              │ │  (soft dependency — Plan 06 freezes the filter API;
       │              │ │   benefits from #1 + #2 having landed first so the
       │              │ │   new tuple-scope bridge shape is live before
       │              │ │   refactor.)
       ▼              ▼ ▼
                  #6 (filter collapse) ← LAST
```

- **#5, #3, #7** are independent internal refactors — land first.
- **#4** is the new primitive; it builds on the unified bridge macro from #5.
- **#1 + #2** are the correctness fixes; both call #4.
- **#6** is the riskiest refactor (touches every fact + cube). Its **hard** dependency is #5 (uniform bridge schema). It has a **soft** dependency on #1 and #2: Plan 06's spec explicitly calls out that landing it before #1+#2 would freeze the filter API on the pre-tuple-scope shape, requiring a second refactor to absorb the new shape later. **Land #6 last** — after #1 and #2 have stabilized so the new tuple-scope bridge shape is live and the filter API can incorporate it correctly the first time.

---

## Acceptance for the initiative

- All 7 children merged.
- `fact_evm_address_balances` and the supply cubes propagate upstream changes within one incremental cycle of the upstream watermark advancing.
- Bridge macros: 4 → 1.
- Filter macros: 12+ → 2.
- Inline Phase 1b detection logic: 0 remaining inline implementations.
- No parity-test regressions across the EVM cube fleet.
- `nextgen_dbt/CLAUDE.md` + `nextgen_dbt/models/core/evm/CLAUDE.md` updated to reference the new primitives.

---

## Not in scope (deliberately)

- View-resolved dim drift detection for cubes (decimals / pricing canonical changes). Separate mechanism, separate plan. Track as a follow-up after #1 + #2 land.
- Migration of `vw_evm_*_labeled` views off the legacy `PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD`. Blocked on the nextgen `dim_address_labels` build.
- The disabled weekly/monthly rollup cubes — decide separately whether to enable + add CI smoke tests or delete.

---

## Related

- #5118 — Generalize stablecoin detection for chain-grain metric cubes without `contract_address`. Closest live precedent for the pattern this initiative formalizes.
- #5115 — Validate `fully_backfill_addresses` before address-balance bridge creation. Adjacent to plan #1.
- #5116 — Push EVM decoded/token-transfer date predicates below dim joins to restore pruning. Adjacent to plan #3.
