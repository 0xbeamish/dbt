# Sequencing

**Purpose:** when to merge the Phase 2 fold-in relative to R1 (quality_hub Dagster wire), R2-R4, R5 (metrics sensor re-arm), Peter's Step 5 ETH parity-cube rebuild, and the cross-fleet ratify gates.

**Source:** Samir Lens 4 — `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-implementation-samir.md` §5.

---

## §1 — Pre-merge ratify gates

Before opening the Phase 2 dbt PR(s):

1. **Path M/F/H decision** (Peter Lens 1 Q1) — Chris ratify on whether parity cubes mirror legacy verbatim (Path M), fix at fold-in (Path F, current Lens 4 default), or hybrid sequenced (Path H). See [`../synthesis/open_questions.md`](../synthesis/open_questions.md).
2. **Path A vs Option X scope** — which gets shipped first? My Lens 4 default: ship Option X Parts 1+2 first (Bolton-authored seed + predicate extension), then Lens 4 add-on case expression (parity-cube zero-out). See [`cross_fleet_sync.md`](cross_fleet_sync.md) §2 Option I/II.
3. **Treasury → premint reclassification** — Ethena MintingV2 (`0x5d3a1Ff…`) is currently classified as `contract_type='treasury'` in the dim, with parent USDe. Option X Part 1 should reclassify to `contract_type='premint'` (semantically distinct per Bolton's [`../nextgen_architecture/treasury_premint_semantic_alignment.md`](../nextgen_architecture/treasury_premint_semantic_alignment.md)). Confirm reclassification (not duplication) is intent.

Without these ratifies, the PR shape risks re-roll. Surface to Lumbergh + Chris.

---

## §2 — Interaction graph

```
                          R5 (metrics sensor re-arm)
                          ★ blocker for daily refresh; NOT for landing
                          │
                          ▼
                  daily_nextgen_metrics_job
                          │
        ┌─────────────────┼─────────────────┐
        ▼                                     ▼
parity_agg_daily_evm_token_transfer_metrics    agg_daily_evm_token_transfer_metrics
        ◀── Option X Part 2 (vw_evm_token_transfers_enriched predicate)        (production cube; unchanged)
        ◀── Lens 4 add-on (legacy_all_filter case expression)
        │
        ▼
vw_comparison_stablecoin_transfer_volume_all
        │
        ▼
agg_comparison_chain_contract_date  ──◀── R2 (is_partial column add, defer)
        │                                ◀── R1 (PR #5563, MERGED — wires QH into Dagster)
        ▼
quality_hub UI / hub backend consumers
```

### Independence + sequencing

- **R1 (quality_hub Dagster wire, PR #5563)** — MERGED 2026-05-13. Provides the daily fire path for QH cubes after metrics_job SUCCESS. Independent of this Phase 2 fold-in. R1 = plumbing; Phase 2 = data correctness flowing through that plumbing.
- **R2 (is_partial column on comparison cubes)** — orthogonal. Defer-able. Doesn't intersect parity logic.
- **R3 (view-vs-cube canonicalization for `agg_quality_hub_summary`)** — orthogonal. Defer-able.
- **R4 (hub backend cache cadence — Gilfoyle PR #245)** — orthogonal. Cache layer auto-invalidates on cube refresh.
- **R5 (metrics sensor re-arm — Slydell-a + Path A/B/C2 blocker chain)** — STILL THE GATE for daily runtime reach. Phase 2 code can ship; daily-refresh data effect depends on R5 or a manual fire.

---

## §3 — Timing alignment with Peter's Step 5

Peter's metrics-mart operational reset Step 5 ([`~/farm-artemis-data/peter/planning/2026-04-30-metrics-mart-operational-reset.md`](#)) is an ETH-first parity-cube rebuild. Two scenarios:

### Scenario A — Phase 2 merges BEFORE Step 5 (RECOMMENDED)

```
   Phase 2 PRs merge → image rebuild
                ↓
   Peter triggers Step 5 ETH parity-cube rebuild
   (dbt run --select parity_agg_daily_evm_token_transfer_metrics --target prod
        --vars '{"only_run_chains": ["ethereum"], "fully_backfill_chains": ["ethereum"],
                 "allow_full_refresh_token_transfer_metrics_parity": true}')
                ↓
   Rebuild picks up new methodology in one shot
   ETH parity cube has correct values from day 1 of new logic
```

**Pro:** clean — one full-refresh, one Snowflake re-materialization cycle. No drift residue.

### Scenario B — Phase 2 merges AFTER Step 5

```
   Peter triggers Step 5 → ETH parity-cube fully-refreshed with OLD methodology
                ↓
   Phase 2 PRs merge → image rebuild
                ↓
   Next daily run rewrites 7-day lookback with NEW methodology
   Historical residue (days outside lookback window) retains OLD methodology
                ↓
   Either: live with historical drift, OR
           file separate full-refresh task (Chris ratify gate on
           allow_full_refresh_token_transfer_metrics_parity)
```

**Con:** historical drift residue OR a second full-refresh cycle.

### Recommendation

**Coordinate with Peter to align Phase 2 merge BEFORE Step 5.** If Step 5 is imminent and Phase 2 PR ratify gates (§1) are still open, defer Step 5 by 1-2 days to land Phase 2 first. Surface to Lumbergh.

---

## §4 — Materialization-guard timing

The Phase 2 fix is NOT a schema change (no new columns; only value semantics shift). So:

- `on_schema_change="append_new_columns"` non-load-bearing
- `protect_from_full_refresh` tag stays on
- 7-day lookback window naturally rewrites recent rows on next run

**Materialization-guard escalation is NOT needed.** The fix lands within the existing incremental envelope.

**Caveat:** if R5 re-arms before Phase 2 ships, the next daily fire AFTER Phase 2 merge runs through the existing lookback path. Effect: latest 7 days of ETH parity cube get the new methodology; days 8-N (historical) retain the old. Closing the historical residue requires the separate full-refresh per Scenario B above OR alignment with Step 5 per Scenario A.

---

## §5 — Post-merge validation

After Phase 2 PR(s) merge + Snowflake re-materializes the parity cube:

1. **Drift closure check** — query `agg_comparison_chain_contract_date` for USDe (`0x4c9edd…68b3`) on 2026-04-30 and confirm the +29.64% drift Joanna documented in `~/farm-artemis-data/lumbergh/planning/2026-05-13-usde-rowlevel-trace-joanna.md` drops to ≈0% (or within the tolerance band in `validation_thresholds.yml`).
2. **Comparison view recompute** — verify `vw_comparison_stablecoin_transfer_volume_all` returns aligned numbers for USDe; check the same for USDT (Tether) + DAI (which should be smaller residual drift per Joanna's caveat about USDT also having premint addresses).
3. **Cross-stablecoin check** — query all ETH stablecoins in `agg_comparison_chain_contract_date` to confirm: (a) no NEW drift introduced on non-premint contracts; (b) drift CLOSED on contracts known to have premint addresses (Ethena USDe, Tether USDT, crvUSD).
4. **Dashboard signal** — Joanna's hub UI cube view should show closed drift. Hub backend cache invalidation per Gilfoyle PR #245 is automatic.

---

## §6 — Out-of-scope deferrals

- **Non-ETH chain rollout** — Phase 2 expansion (per [`backwards_compat_rollout.md`](backwards_compat_rollout.md) §2). Each chain has its own Path M/F/H decision per Peter's per-chain coverage matrix.
- **Bridge fold-in for chains other than ETH** — Tron has explicit `is_bridge_mint` / `is_bridge_burn` in its legacy branch; mirroring those is a separate question.
- **R5 re-arm** — its own blocker chain (Slydell-a + Path A/B/C2). Daily refresh of parity cube is gated on R5; Phase 2 code lands without R5 clearing.
- **Cache cadence (R4)** — Layer 4 review of Gilfoyle PR #245. Out of dbt scope.

---

## Cross-references

- [`minimal_parity_cube_fix.md`](minimal_parity_cube_fix.md) — the parity-cube change
- [`source_data_ingestion.md`](source_data_ingestion.md) — seed-CSV maintenance
- [`cross_fleet_sync.md`](cross_fleet_sync.md) — PR sequencing + fleet scope
- [`backwards_compat_rollout.md`](backwards_compat_rollout.md) — ETH-only Phase 1 mechanism
- [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) — Path M/F/H ratify context
- [`../synthesis/open_questions.md`](../synthesis/open_questions.md) — open ratify calls
- [`../nextgen_architecture/option_x_recommendation.md`](../nextgen_architecture/option_x_recommendation.md) — Bolton's architecture path
