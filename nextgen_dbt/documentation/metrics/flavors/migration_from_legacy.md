# Migration from Legacy Flavors → `_raw` + `_scrubbed`

**Status:** Ratified design 2026-05-18. PRs in flight per the sequencing below.
**Self-contained** per Chris tg 4625 durable-source-of-truth rule. All decisions explained inline; no external planning doc references.

**Read this as the route forward.** Some retired surfaces may still exist on `main` until the cleanup phases land. Their presence does not change the ratified direction: `_p2p` and `_artemis` sunset from QH / production metric consumption, while their legacy facts and methodology docs remain available for historical reference.

## What changes

| Aspect | Before (legacy) | After (ratified design) |
|---|---|---|
| Number of flavor cubes per metric | 3 (production raw + parity legacy-recreation + per-branch legacy facts) | 1 (single materialized cube with paired `_raw` + `_scrubbed` columns) |
| Flavor names in nextgen | `_all`, `_p2p`, `_artemis` (via parity branches) | `_raw`, `_scrubbed` |
| QH migration axes | 3 (`status_lg_all`, `status_lg_p2p`, `status_lg_artemis`) | 1 (`status_lg_scrubbed`, formerly `status_lg_parity`) |
| Parity cube role | Materialized `parity_agg_*` table, sibling to production | Retired post-soak; replaced by `_scrubbed` column |
| Legacy `_p2p` flavor | Active source for parity tests + QH metric | **SUNSET ENTIRELY** in nextgen (Chris tg 4543/4631). NO methodology inheritance. Legacy fact retained on disk for historical reference. |
| Legacy `_artemis` flavor | Active source for parity tests | **SUNSET ENTIRELY** in nextgen (Chris tg 4543/4569). `_artemis`'s distinguishing methodology (MEV exclusion, broader intra-CEX/MM same-sub-category, Ethena c2c removal) is **NOT inherited into `_scrubbed`** — per Chris tg 4569 explicit ratify, `_scrubbed` is legacy `_all` filter set ONLY. Legacy fact retained on disk for historical reference. |
| Wallet-dependent labels (8 of 14 in `classify_labeled_transfer_type`) | Emitted + consumed by metric layer | EMIT preserved; metric-tier consumers removed during Option C cleanup (Chris tg 4631) |
| `eoa_addresses` join in supply cubes | LEFT JOIN with `is_wallet` flag for `p2p_supply_*` columns | Removed by the cleanup path when `p2p_supply_*` columns retire |
| `eoa_addresses` join in 4 labeled views | LEFT JOIN with `is_wallet` flag for `labeled_transfer_type` classification | KEPT (PR #4736); load-bearing for ~100 downstream consumers |

## What stays the same

- All 26 chain `ez_<chain>_stablecoin_metrics_by_address_with_labels` models continue to exist and are production-tagged. They get re-pointed to read `_raw` / `_scrubbed` columns instead of `_all` / `_p2p` / `_artemis` legacy facts in a future migration pass.
- The 6 stablecoin metrics surfaced in QH (transfer_volume_all, dau, transfer_count, supply, tokenholder_count) continue to exist with `_scrubbed` semantic. `_p2p` metric is dropped from QH (Option C per Chris tg 4631).
- The labeled view `vw_evm_token_transfers_labeled` is the source-of-truth and unchanged.
- The pricing layer (B-path / C-path / waterfall) is unchanged.
- All 8 wallet-dependent `labeled_transfer_type` values continue to emit (Option C — keep labels, drop metric-tier consumers).

## What Gets Retired By The Rollout

- `parity_agg_daily_token_transfer_metrics` (and sibling parity cubes) — materialization drops post-soak; `_scrubbed` column replaces it.
- `_p2p` flavor as a QH parity test axis — dropped; no `status_lg_p2p` going forward.
- `_artemis` flavor as a QH parity test axis — dropped; no `status_lg_artemis` going forward.
- The `_p2p` branch in `compare_stablecoin_volume_for_branch.sql` macro — eliminated.
- The `_artemis` branch in `compare_stablecoin_volume_for_branch.sql` macro — eliminated.
- `vw_comparison_stablecoin_transfer_volume_p2p.sql` — deleted (Option C cleanup).
- `vw_evm_p2p_transfer_metrics.sql` — deleted (Option C cleanup).
- `p2p_stablecoin_*` + `artemis_stablecoin_*` entries in `metric_catalog_seed.csv` — removed (Option C cleanup).
- `p2p_supply_usd`, `p2p_supply_native`, `p2p_holder_count` columns from `agg_daily_evm_token_supply` + `agg_daily_evm_token_supply_chain` — removed with the `_p2p` sunset.
- `eoa_addresses` LEFT JOIN from the supply cubes — removed once `p2p_supply_*` columns are gone.

**NOT retired:**
- Legacy `fact_<chain>_stablecoin_metrics_p2p` / `_artemis` fact tables remain on disk. Historical record. Queries against them are not blocked, but no QH / production code path consumes them.
- The labeled-view `eoa_addresses` joins stay where load-bearing for `labeled_transfer_type` classification consumed by `_raw` cube + downstream analyst queries.
- The 8 wallet-dependent `labeled_transfer_type` values (p2p, cex_*, defi_*, wallet_to_contract, contract_to_wallet) continue to emit in the labeled views per Option C ratify.
- Historical documentation (`legacy_methodology/`, `definitions/`, etc.) preserved for reference (including the historical `_p2p` / `_artemis` methodology descriptions).

## Sequencing (PR-by-PR)

**Phase 1 — Foundation (DONE or IN FLIGHT):**

- **#4724** (DONE) — D1 dispatch (ETH parity rollout sequencing).
- **#4727** (DONE) — Bootstrap (legacy dim → nextgen seed migration).
- **#4731** (DONE) — `trace-contract-pair-upstream` methodology skill (analyst dispatch).
- **#4733** (DONE) — ratified flavor design docs at `flavors/`.
- **#4734** (DONE) — A1 spine bug fix (Peter): `ROW_NUMBER` PARTITION BY chain corrected. Supply rows expand 34x post-merge (affects both `_raw` + `_scrubbed` supply columns; expected).
- **#4735** (DONE) — drift-fix (banners + INDEX + inventory + sunset_decisions_log) for the existing `metrics/` directory.
- **#4736** (DONE) — EOA partial drop: supply-cube joins drop (`p2p_supply_*` were `_p2p` flavor mirrors); labeled-view joins stay. Also side-effect-resolved A2 4XL parallelism bug.
- **#4737** — closed (no surviving artifact).

**Phase 2 — Single-cube materialization (PENDING):**

1. Land `agg_daily_token_transfer_metrics` with paired `_raw` + `_scrubbed` columns. Preserve existing column names as aliases for `_raw` initially (avoids breaking current consumers).
2. Validate empirically that `_scrubbed ≈ legacy_all` within tolerance for top-10 contracts per chain.
3. Add `_scrubbed`-column reads to QH comparison cubes. Add `status_lg_scrubbed`. Keep `status_lg_parity` reading from parity cube as a redundant safety surface during cutover.

**Phase 3 — Consumer migration (PENDING):**

4. Re-point `stablecoin_metrics_automatic_labels` macro to read `_raw` + `_scrubbed` from the new cube instead of `_all` + `_p2p` + `_artemis` from legacy facts. Cascades through all 26 chain `ez_*_stablecoin_metrics_by_address_with_labels` models. Per-chain validation pass.

**Phase 4 — Parity cube retirement (PENDING):**

5. After ~30-day soak with `status_lg_scrubbed` healthy, drop parity cube materialization. Drop `status_lg_parity` column from QH.

**Phase 5 — Option C label-tier cleanup (PENDING):**

6. Delete `vw_comparison_stablecoin_transfer_volume_p2p.sql` + `vw_evm_p2p_transfer_metrics.sql`. Drop `_p2p`/`_artemis` branches from `compare_stablecoin_volume_for_branch.sql` macro. Remove `p2p_stablecoin_*` + `artemis_stablecoin_*` entries from `metric_catalog_seed.csv`.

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
| Forgot-to-update-`_scrubbed`-half-of-a-paired-measure silent bug | Schema test: assert all measure columns come in `_raw` + `_scrubbed` pairs; lint at PR-time |
| `_p2p` consumers exist outside the dbt repo (Hex / Looker / ad-hoc analyst SQL) | Phase 5 cutover comms calls out deprecation; provide rewrite recipe (most `_p2p` queries can re-derive from `_raw` filtered on `labeled_transfer_type IN ('p2p', 'cex_deposit', 'cex_withdrawal')`) |
| `_artemis` consumers ask why their values can't be reproduced from `_scrubbed` | Cutover comms explicitly state: `_artemis` methodology (MEV exclusion, Ethena c2c removal, broader intra-CEX/MM) is NOT preserved in `_scrubbed`. Consumers needing legacy `_artemis` values continue to query `fact_<chain>_stablecoin_metrics_artemis` on disk. No nextgen rebuild planned. |
| QH `status_lg_parity` consumers exist on the Heroku frontend | Phase 2 keeps `status_lg_parity` populated during cutover; rename to `status_lg_scrubbed` happens after Erlich's frontend updates |
| A1 spine bug (Peter #4734) supply rows expand 34x — query plans may shift | Pre-merge validation of cube row count + post-merge monitor on query latency; warehouse-size adjustment if needed |
| Bronze ethereum genesis hard-set 7/29 (bronze_ethereum_genesis_transactions:47-51) — INTENTIONAL (avoids CoinGecko 7/30 collision; visually identifiable) | Documented; no change planned |

## Empirical evidence

USDe (`0x4c9edd5852cd905f086c759e8383e09bff1e68b3`) on Ethereum 2026-05-16:
- legacy `_all` = $410M — `_scrubbed` mirrors this
- parity cube (≈ future `_scrubbed` column) = $410M (~0.05% off, validates `_scrubbed` design)
- production cube (≈ future `_raw` column) = $579M (+41%, validates `_raw` distinctness)
- legacy `_artemis` = $295M (-28% vs `_all`, due to Ethena c2c removal). **NOT inherited into `_scrubbed`** — the `_artemis` methodology is sunset entirely.
- legacy `_p2p` = $17M (transfer-type subset, irrelevant to nextgen design)

USDT ETH 2026-05-16: legacy `_all` $7.81B; nextgen production $8.03B (+2.78%). Smaller delta because USDT is p2p-dominant.

## In-repo cross-references

- [`README.md`](README.md) — overview
- [`raw.md`](raw.md) — `_raw` flavor definition
- [`scrubbed.md`](scrubbed.md) — `_scrubbed` flavor definition
- [`decisions_log.md`](decisions_log.md) — chronological canonical decisions log with tg msg IDs
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical EOA-join verdict (PR #4736)
- [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md) — Option C ratify audit for the 8 wallet-dependent labels
- [`../sunset_decisions_log.md`](../sunset_decisions_log.md) — historical sunset log (this PR's `decisions_log.md` is the canonical replacement)
- [`../legacy_methodology/`](../legacy_methodology/) — historical SQL archaeology for `_all`/`_p2p`/`_artemis` filter sets
- [`../INDEX.md`](../INDEX.md) — engineering team nav-pointer
