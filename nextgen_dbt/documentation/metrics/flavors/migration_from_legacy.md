# Migration from Legacy Flavors → `_observed` + `_filtered`

**Status:** Ratified. PRs in flight per the sequencing below.
**Self-contained** — all decisions explained inline; no external planning doc references.

**Read this as the route forward.** Some retired surfaces may still exist on `main` until the cleanup phases land. Their presence does not change the ratified direction: `_p2p` and `_artemis` sunset from QH / production metric consumption, while their legacy facts and methodology docs remain available for historical reference.

## What changes

| Aspect | Before (legacy) | After (ratified design) |
|---|---|---|
| Number of flavor cubes per metric | 3 (production raw + parity legacy-recreation + per-branch legacy facts) | 1 (single materialized cube with paired `_observed` + `_filtered` columns) |
| Flavor names in nextgen | `_all`, `_p2p`, `_artemis` (via parity branches) | `_observed`, `_filtered` |
| QH migration axes | 3 (`status_lg_all`, `status_lg_p2p`, `status_lg_artemis`) | 3 derived from 2 flavors (`status_legacy_vs_scrubbed`, `status_legacy_vs_raw`, `status_scrubbed_vs_raw`) — full-word `vs` pattern ratified PR #4830 |
| Parity cube role | Materialized `parity_agg_*` table, sibling to production | RETIRED — source files removed; paired columns landed on production cubes |
| Legacy `_p2p` flavor | Active source for parity tests + QH metric | **SUNSET ENTIRELY** in nextgen. NO methodology inheritance. Legacy fact retained on disk for historical reference. |
| Legacy `_artemis` flavor | Active source for parity tests | **SUNSET ENTIRELY** in nextgen. `_artemis`'s distinguishing methodology (MEV exclusion, broader intra-CEX/MM same-sub-category, Ethena c2c removal) is **NOT inherited into `_filtered`** — `_filtered` is legacy `_all` filter set ONLY. Legacy fact retained on disk for historical reference. |
| Wallet-dependent labels (8 of 14 in `classify_labeled_transfer_type`) | Emitted + consumed by metric layer | EMIT preserved; metric-tier consumers removed during Option C cleanup |
| `eoa_addresses` join in supply cubes | LEFT JOIN with `is_wallet` flag for `p2p_supply_*` columns | Removed by the cleanup path when `p2p_supply_*` columns retire |
| `eoa_addresses` join in 4 labeled views | LEFT JOIN with `is_wallet` flag for `labeled_transfer_type` classification | KEPT (PR #4736); load-bearing for ~100 downstream consumers |

## What stays the same

- All 27 chain `ez_<chain>_stablecoin_metrics_by_address_with_labels` models (Phase 1a covers 27 chains; chain count rose from 26 → 27 when provenance was added to the breakdown silver `chain_list`) continue to exist and are production-tagged. They get re-pointed to read `_observed` / `_filtered` columns instead of `_all` / `_p2p` / `_artemis` legacy facts in a future migration pass.
- The 6 stablecoin metrics surfaced in QH (transfer_volume_all, dau, transfer_count, supply, tokenholder_count) continue to exist with `_filtered` semantic. `_p2p` metric is dropped from QH (Option C ratified).
- The labeled view `vw_evm_token_transfers_labeled` is the source-of-truth and unchanged.
- The pricing layer (B-path / C-path / waterfall) is unchanged.
- All 8 wallet-dependent `labeled_transfer_type` values continue to emit (Option C — keep labels, drop metric-tier consumers).

## What Gets Retired By The Rollout

Status as of 2026-05-20 (✅ done, 📋 still pending on `main`):

- ✅ `parity_agg_daily_evm_token_*` (and sibling parity cubes) — source files removed; production cubes emit paired `_observed` + `_filtered` columns directly.
- ✅ `vw_comparison_stablecoin_transfer_volume_p2p.sql` — deleted from `models/quality_hub/comparison/`.
- ✅ `p2p_supply_usd`, `p2p_supply_native`, `p2p_holder_count` columns from `agg_daily_evm_token_supply` + `agg_daily_evm_token_supply_chain` — removed.
- ✅ `eoa_addresses` LEFT JOIN from the supply cubes — removed (PR #4736).
- 📋 `vw_evm_p2p_transfer_metrics.sql` — STILL EXISTS at `nextgen_dbt/models/metrics/evm/`. Slated for Option C cleanup.
- 📋 `macros/comparison/legacy_p2p_filter.sql` — STILL EXISTS. Slated for cleanup once Option C lands.
- 📋 `p2p`/`artemis` branches in `macros/comparison/compare_stablecoin_volume_for_branch.sql` — STILL PRESENT. Slated for elimination.
- 📋 `p2p_stablecoin_*` (6 rows) + `artemis_stablecoin_*` (4 rows) entries in `nextgen_dbt/models/metrics/seeds/metric_catalog_seed.csv` — STILL PRESENT. Slated for removal.
- 📋 `_p2p`/`_artemis` flavor as a QH parity test axis — already dropped from labels (`status_legacy_vs_*` only, no `status_lg_p2p`/`_artemis`).

**NOT retired:**
- Legacy `fact_<chain>_stablecoin_metrics_p2p` / `_artemis` fact tables remain on disk. Historical record. Queries against them are not blocked, but no QH / production code path consumes them.
- The labeled-view `eoa_addresses` joins stay where load-bearing for `labeled_transfer_type` classification consumed by `_observed` cube + downstream analyst queries.
- The 8 wallet-dependent `labeled_transfer_type` values (p2p, cex_*, defi_*, wallet_to_contract, contract_to_wallet) continue to emit in the labeled views per Option C ratify.
- Historical documentation (`legacy_methodology/`, `definitions/`, etc.) preserved for reference (including the historical `_p2p` / `_artemis` methodology descriptions).

## Sequencing (PR-by-PR)

**Phase 1 — Foundation (DONE or IN FLIGHT):**

- **#4724** (DONE) — D1 dispatch (ETH parity rollout sequencing).
- **#4727** (DONE) — Bootstrap (legacy dim → nextgen seed migration).
- **#4731** (DONE) — `trace-contract-pair-upstream` methodology skill (analyst dispatch).
- **#4733** (DONE) — ratified flavor design docs at `flavors/`.
- **#4734** (DONE) — A1 spine bug fix (Peter): `ROW_NUMBER` PARTITION BY chain corrected. Supply rows expand 34x post-merge (affects both `_observed` + `_filtered` supply columns; expected).
- **#4735** (DONE) — drift-fix (banners + INDEX + inventory + sunset_decisions_log) for the existing `metrics/` directory.
- **#4736** (DONE) — EOA partial drop: supply-cube joins drop (`p2p_supply_*` were `_p2p` flavor mirrors); labeled-view joins stay. Also side-effect-resolved A2 4XL parallelism bug.
- **#4737** — closed (no surviving artifact).

**Phase 2 — Single-cube materialization (DONE):**

1. ✅ `agg_daily_evm_token_transfer_metrics` (and supply/chain/symbol siblings, weekly + monthly rollups) ship with paired `_observed` + `_filtered` columns. Production-tagged.
2. ✅ Empirical validation against `_filtered ≈ legacy_all` within tolerance (USDe ETH 2026-05-16: parity $409.6M vs legacy `_all` $409.8M, ~0.05% diff).
3. ✅ `_filtered`-column reads added to QH comparison cubes. `status_legacy_vs_scrubbed` + `status_legacy_vs_raw` + `status_scrubbed_vs_raw` ship via PR #4830.

**Phase 3 — Consumer migration (PARTIAL):**

4. Re-point legacy consumers to read `_observed` + `_filtered` columns from the new cubes. Status: nextgen cubes are production-tagged but legacy `ez_<chain>_stablecoin_metrics_by_address_with_labels` models still read the legacy `_all` / `_p2p` / `_artemis` facts. Per-chain cutover sequencing is captured in `../decisions/2026-05-19-path-a-regen-sequencing.md`.

**Phase 4 — Parity cube retirement (DONE):**

5. ✅ Parity cube source files removed; `_filtered` lives as a column on the production cubes.

**Phase 5 — Option C label-tier cleanup (PARTIAL):**

6. Cleanup of transitional surfaces. Status: `vw_comparison_stablecoin_transfer_volume_p2p.sql` deleted; `p2p_supply_*` columns + EOA join removed. Still pending: `vw_evm_p2p_transfer_metrics.sql`, `macros/comparison/legacy_p2p_filter.sql`, `p2p`/`artemis` branches in `compare_stablecoin_volume_for_branch.sql`, and the `p2p_stablecoin_*`/`artemis_stablecoin_*` rows (6+4) in `metric_catalog_seed.csv`.

**Phase 6 — Protocol-contracts unified design (DONE via PRs #4796/#4797/#4801/#4804/#4813/#4814/#4827/#4830):**

7. ✅ `peg_stability_mechanism` umbrella, junction crosswalk dim, two-filter anti-join via `scrubbed_exclusion_*()` macros, QH vocabulary rename. See `../decisions/2026-05-19-*.md` for the per-PR ratification chronology.

**Phase 6 — View-tier refactor (FOLLOW-UP, queued):**

7. Bolton GH issue (separate, in flight): tier `vw_evm_token_transfers*` by join-load post in-flight PRs. Not blocking the flavor work; queued as a separate workstream.

## Ownership

| Phase | Owner |
|---|---|
| 1 (in flight + done) | Mixed (Peter / Joanna / parallel engineer) |
| 2 — single-cube materialization | Peter (cube authoring + parity validation) |
| 3 — consumer migration | Peter (macro + per-chain `ez_*` rewires) |
| 4 — parity cube retirement | Peter |
| 5 — Option C cleanup | Peter |
| 6 — view-tier refactor | Bolton (separate GH issue) |

## Risks + mitigations

| Risk | Mitigation |
|---|---|
| `_scrubbed` doesn't exactly match legacy `_all` due to intra-CEX filter scope difference | Phase 2 includes empirical validation; if gap > 1%, audit the intra-CEX filter scope (legacy `_all` is tx-level; current parity cube may apply broader sub-category filter) |
| Wide-cube schema bloat (~2x columns) hurts query performance | Cube is already grain-keyed; wide columns scan-time cost is marginal. If a consumer only needs one flavor, they SELECT only that column |
| Forgot-to-update-`_filtered`-half-of-a-paired-measure silent bug | Schema test: assert all measure columns come in `_observed` + `_filtered` pairs; lint at PR-time |
| `_p2p` consumers exist outside the dbt repo (Hex / Looker / ad-hoc analyst SQL) | Phase 5 cutover comms calls out deprecation; provide rewrite recipe (most `_p2p` queries can re-derive from `_raw` filtered on `labeled_transfer_type IN ('p2p', 'cex_deposit', 'cex_withdrawal')`) |
| `_artemis` consumers ask why their values can't be reproduced from `_scrubbed` | Cutover comms explicitly state: `_artemis` methodology (MEV exclusion, Ethena c2c removal, broader intra-CEX/MM) is NOT preserved in `_scrubbed`. Consumers needing legacy `_artemis` values continue to query `fact_<chain>_stablecoin_metrics_artemis` on disk. No nextgen rebuild planned. |
| QH `status_lg_parity` consumers exist on the Heroku frontend | Phase 2 keeps `status_lg_parity` populated during cutover; rename to `status_legacy_vs_scrubbed` happens after Erlich's frontend updates |
| A1 spine bug (Peter #4734) supply rows expand 34x — query plans may shift | Pre-merge validation of cube row count + post-merge monitor on query latency; warehouse-size adjustment if needed |
| Bronze ethereum genesis hard-set 7/29 (bronze_ethereum_genesis_transactions:47-51) — INTENTIONAL (avoids CoinGecko 7/30 collision; visually identifiable) | Documented; no change planned |

## Empirical evidence

USDe (`0x4c9edd5852cd905f086c759e8383e09bff1e68b3`) on Ethereum 2026-05-16:
- legacy `_all` = $410M — `_scrubbed` mirrors this
- parity cube (≈ future `_scrubbed` column) = $410M (~0.05% off, validates `_scrubbed` design)
- production cube (≈ future `_observed` column) = $579M (+41%, validates `_observed` distinctness)
- legacy `_artemis` = $295M (-28% vs `_all`, due to Ethena c2c removal). **NOT inherited into `_scrubbed`** — the `_artemis` methodology is sunset entirely.
- legacy `_p2p` = $17M (transfer-type subset, irrelevant to nextgen design)

USDT ETH 2026-05-16: legacy `_all` $7.81B; nextgen production $8.03B (+2.78%). Smaller delta because USDT is p2p-dominant.

## In-repo cross-references

- [`README.md`](README.md) — overview
- [`observed.md`](observed.md) — `_observed` flavor definition
- [`filtered.md`](filtered.md) — `_filtered` flavor definition
- [`decisions_log.md`](decisions_log.md) — chronological canonical decisions log
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical EOA-join verdict (PR #4736)
- [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md) — Option C ratify audit for the 8 wallet-dependent labels
- [`../sunset_decisions_log.md`](../sunset_decisions_log.md) — historical sunset log (this PR's `decisions_log.md` is the canonical replacement)
- [`../legacy_methodology/`](../legacy_methodology/) — historical SQL archaeology for `_all`/`_p2p`/`_artemis` filter sets
- [`../INDEX.md`](../INDEX.md) — engineering team nav-pointer
