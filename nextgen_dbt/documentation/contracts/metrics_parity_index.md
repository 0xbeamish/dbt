# Metrics-mart parity index — README

Companion to `nextgen_dbt/contracts/metrics_parity_index.yml`. The YAML is the machine-readable contract (consumed by the `dbt_parity` Dagster asset and a future Claude Skill); this file is the human-facing documentation. The split mirrors the existing `documentation/plans/` + `documentation/operations/` convention — machine artifacts live under their own top-level dir (`contracts/`), human docs are domain-prefixed under `documentation/`.

## Purpose

The parity index is the **input to the ETH-only parity gate** (and broader chain rollouts after). For each canonical v1 stablecoin metric it captures:

- the **legacy** extraction path that runs in production today (table + query + reference to the macro that builds the source);
- the **nextgen** extraction path against the corresponding metrics-mart cube;
- a **per-metric tolerance** (relative / absolute / directional) used to grade pass / warn / fail when the two values are compared;
- the **owner** to escalate to when a row fails;
- a **parity_status** classification to tell consumers what to expect.

Lifted from `joanna/planning/2026-04-27-eth-only-rollout-validation.md §F` per the synthesis-doc §C1 (Phase 0 #2 sequencing).

## Chain filter convention — use the `chain` slug

When filtering cube tables (and labeled views) by chain, reach for the `chain` column. The two chain-related columns look interchangeable in a column list but they're semantically distinct:

- **`chain`** — readable slug (`'ethereum'`, `'arbitrum'`, `'polygon'`). The canonical filter + display column. Consistent with `vw_evm_token_transfers_labeled` and the parity test macros.
- **`artemis_chain_id`** — deterministic hash of `(chain, vm_type)`, computed in `silver_chains_metadata.sql`. Hash-opaque values like `'73a93f37027f1e0ef...'`. Immutable surrogate FK for joins to `dim_chains_metadata` (the hash survives SCD2 churn — chain renames in the dim don't break fact-table FKs). Filtering on it requires the literal hash, not the slug.

`metric_pair.nextgen.query` strings in this index all use `WHERE chain = 'ethereum'` for ETH-only gating. The trap to avoid: `WHERE artemis_chain_id = 'ethereum'` *parses cleanly and runs* — it just returns zero rows, because the string `'ethereum'` never matches a hash like `'73a93f37027f1e0ef...'`. Under the gate window, that silently shows up as "all metrics drift to zero" rather than a query error, which makes the misuse hard to spot.

If you're authoring a new `metric_pair` query, mirror the existing pattern: filter on `chain` with the readable slug. The `artemis_chain_id` column also appears in cube grain (e.g. as part of `metric_hash`) — that's an internal grain artifact and consumers can treat it as opaque. Use `artemis_chain_id` for filters only when you already hold a resolved hash (e.g. one carried through from `dim_chains_metadata`).

## How to use

1. Pick a metric_pair entry by `metric_name`.
2. Substitute the placeholders:
   - `<DATE_RANGE_START>` and `<DATE_RANGE_END>` — ISO date strings (`'YYYY-MM-DD'`) bounding the gate window. For the ETH-only gate, the recommended window is `current_date - 31` through `current_date - 1`.
   - `<CONTRACT_LIST>` — the lowercased stablecoin contract universe for the chain. Resolve via:
     ```sql
     SELECT LOWER(contract_address)
     FROM gold_protocol_contracts
     WHERE asset_class = 'stablecoin'
       AND chain = '<chain>'
       AND is_current = TRUE
     ```
     This tracks the SCD2 universe and matches the parity-test macro's `get_stablecoin_contracts(chain)`.
3. Run both `legacy.query` and `nextgen.query` against Snowflake (read-only).
4. Compare with `tolerance`:
   - `relative` — fractional drift tolerance (`abs(nx - lg) / GREATEST(abs(nx), abs(lg))`). 0 means exact match required.
   - `absolute` — integer absolute difference tolerance (used for counts).
   - `absolute_usd` — USD floor / ceiling on absolute drift (used for volumes / supplies / fees).
   - `direction` — `bidirectional` (any drift counts) or `nx_below_lg_only` (only flag the surprising direction).
   - `type: sanity_only` — no parity comparison; the metric is nextgen-only and the row defines a sanity-check protocol instead.
5. On fail, escalate to `owner_on_failure`.

## `parity_status` enum

Values match `nextgen_dbt/models/metrics/seeds/metric_catalog_seed.csv`:

| Value | Meaning |
|---|---|
| `parity_warn` | Comparable to legacy via the per-chain compare suite. Nonzero drift is real and tracked. |
| `parity_drift_known` | Expected directional drift between nextgen and legacy. Test only fires on the surprising direction (per `compare_stablecoin_volume_for_branch.sql:218-222`). |
| `pending_phase_2` | Cube ships in Phase 2; legacy compare not yet wired into the formal compare-test surface. Index entry gives the side-by-side query pair so a runner can still produce a verdict. |
| `nextgen_only` | No legacy parity for this metric. Validation is sanity-only (NULL / non-negative / cross-check against external truth like Tether transparency reports). |

## Tolerance shape variants

Across the 21 entries the YAML uses 6 distinct tolerance shapes. A consuming tool's `_classify` step needs to dispatch on the shape, since each maps to a different pass/warn/fail evaluation. Enumerated here so the next consumer doesn't reinvent the dispatch.

| # | Shape | Where used | Pass/warn/fail logic |
|---|---|---|---|
| 1 | `{relative, absolute_usd, direction, notes}` | USD-denominated volumes — `stablecoin_transfer_volume_all/p2p`, `stablecoin_supply`, `p2p_stablecoin_supply`, `stablecoin_fees_usd`, the entity volume anchors. | Outside-rel-AND-outside-abs is **fail**; either-within is **pass**. The two-knob OR-floor matches the macro contract in `compare_stablecoin_volume_for_branch.sql`. `direction: bidirectional` flags both directions; `direction: nx_below_lg_only` flags only the surprising direction (artemis branch). |
| 2 | `{relative, absolute, direction, notes}` | Count metrics — `stablecoin_dau`, `stablecoin_unique_receivers`, `stablecoin_unique_active_addresses`, `stablecoin_tokenholder_count`, `p2p_stablecoin_tokenholder_count`, `artemis_stablecoin_dau`. | Same OR-floor logic as shape 1, but `absolute` is an integer count tolerance (e.g., `1` for the day-boundary dedup-timing floor on distinct counts). |
| 3 | `{relative, absolute_usd: null, direction, notes}` | Per-row metrics where an absolute USD floor doesn't apply — `avg_stablecoin_fees_usd`, `median_stablecoin_fees_usd`. | Relative-only check. Outside-rel is **fail**; within-rel is **pass**. The `absolute_usd: null` is explicit (not omitted) so downstream parsers don't infer a default. |
| 4 | `{absolute: 1, relative: 0, direction, notes}` | Exact-count expectations — `stablecoin_daily_txns` under the macro's daily-fired context. | Treats `absolute=1` as a ±1 floor for midnight-cutoff drift between independent pipelines; relative=0 means no proportional band. |
| 5 | `{type: sanity_only, notes}` | Nextgen-only metrics — `mint_volume_usd`, `burn_volume_usd`, `cex_deposit_volume_usd`, `cex_internal_volume_usd`. | Do **not** run the legacy query. Run the nextgen query and apply: `IS NOT NULL`, `>= 0`, plus any cross-check assertions in the entry's notes. Emit `pass` / `sanity_fail` (no warn band). |
| 6 | (no `tolerance` block) | Reserved — currently unused, but consumers should treat as informational-only. | Implicit nextgen-only path with no validation contract. A consuming tool should refuse to run a metric pair whose tolerance is unspecified, rather than guess. |

A consuming tool should dispatch on `tolerance.type` first (catches shape 5), then on the presence of `tolerance.relative` / `tolerance.absolute` / `tolerance.absolute_usd` (shapes 1–4). Unknown shape = fail-loud.

## Skipped behavior — entries that reference not-yet-populated cubes

Several index entries point at cubes that ship `enabled=false` initially and only flip on via wave-enable PRs. The compiled SQL and `Snowflake.METRICS.<table>` FQN exists in the YAML before the cube is enabled — but the table won't exist (or will be empty) in Snowflake until the cube has been materialized in prod.

Affected entries (as of 2026-04-29):

| Entry | Source cube | Status |
|---|---|---|
| `stablecoin_dau` | `agg_daily_evm_token_metrics_chain` (Phase 1.3) | Wave 1 enabled (#4100); populated on next prod run |
| `stablecoin_unique_receivers` | `agg_daily_evm_token_metrics_chain` (Phase 1.3) | same |
| `tether_eth_transfer_volume_all` | `agg_daily_evm_token_metrics_by_entity` (Phase 1.10) | not yet in any wave |
| `circle_eth_transfer_volume_all` | `agg_daily_evm_token_metrics_by_entity` (Phase 1.10) | not yet in any wave |

`stablecoin_unique_active_addresses` reads the labeled view directly (`vw_evm_token_transfers_labeled`, always available), so it is not subject to this consideration even though listed in #4097.

A consuming tool (the `parity-check` skill, the `dbt_parity` Dagster asset per PR #5478) **should catch the "table does not exist" / "0 rows for the (chain, date_range) slice" error and emit `skipped` with reason `cube_not_populated`** — counted as a skipped metric in the run summary, NOT as a failure. The `dbt_parity` asset implements this catch-and-skip pattern; ad-hoc analysts running the queries by hand should expect the same and not page on the absence.

Once a referenced cube has been enabled AND its first prod refresh has landed, a re-run of the parity-check produces real comparisons. The YAML does not need to be edited as cubes enable — the entries are declarative, not gated.

## Behavior on `parity_status` (consumer / skill spec)

A consuming tool (the `parity-check` skill, a Dagster sensor, or a hand-run analyst script) should branch on `parity_status` per this table. **The index does not encode pass/fail logic — only the data + tolerances; this section binds them to behavior.**

| `parity_status` | Behavior |
|---|---|
| `parity_warn` | Run both queries. Compare the two values with `tolerance.relative` and either `tolerance.absolute` (for count metrics) or `tolerance.absolute_usd` (for USD-denominated metrics). Outside-rel-AND-outside-abs is a fail; either-within is a pass — the two-knob OR-floor pattern matches the macro contract. Emit `pass` / `warn` / `fail`. Persist `(legacy_value, nextgen_value, abs_diff, rel_diff, verdict)` for the day. |
| `parity_drift_known` | Run both queries. Compare per `tolerance` but treat as **informational** — `nx > lg` is expected (e.g. artemis-branch non-max-collapse delta) and should not page on-call. The macro's directional logic is encoded in `tolerance.direction: nx_below_lg_only` — a tool implementing this should fail / warn ONLY when `nextgen_value < legacy_value` AND the relative drift exceeds tolerance; otherwise emit a `drift_expected` informational verdict. |
| `pending_phase_2` | **Skip silently if the nextgen cube is not yet enabled for the target chain** (the cube ships `enabled=false` in its config until the cube-enable PR per phase). Skip with reason `cube_not_enabled` — counted as a skipped metric in run summary, NOT as a failure. Once the cube is enabled (chain has materialized rows), promote the entry to act like `parity_warn` (run both, compare, emit pass/warn/fail). The `pending_phase_2` flag is operational, not semantic — it means "test surface not yet wired"; the data semantic is the same as `parity_warn`. |
| `nextgen_only` | Do **not** run the legacy query (no legacy comparison exists at this grain). Run the nextgen query and apply the `tolerance.type: sanity_only` checks: `IS NOT NULL`, `>= 0`, plus any cross-check assertions in the entry's notes. Emit `pass` / `sanity_fail` (no warn band). |

A tool encountering an unrecognized `parity_status` should fail-loud rather than silently skip.

## Database / schema overrides for dev runs

The legacy queries hardcode `PC_DBT_DB.PROD.fact_<chain>_*` paths and the nextgen queries hardcode `CORE.METRICS.DAILY_*` and `GOLD.EVM.*`. **Consuming tools must accept `--legacy-database`, `--legacy-schema`, `--nextgen-database`, `--nextgen-schema` overrides** (or equivalent config) so dev runs land on the developer's clone schemas (`PC_DBT_DB.DEV_<USERNAME>`) rather than prod. Dev runs against prod compute are wasteful and risk noisy reads of in-progress backfills.

Implementation hint for a skill: do a templated string substitution before submitting to Snowflake. The placeholders aren't formalized in the YAML (the SQL is human-readable verbatim), so the substitution is by FQN prefix-match — replace the leading `PC_DBT_DB.PROD.` / `CORE.METRICS.` / `GOLD.EVM.` tokens. A future revision could formalize FQN as a top-level field per cube if the substitution-by-prefix gets brittle.

## `schema_caveat` semantics

A `schema_caveat` field on a `nextgen` block flags a column-name or grain uncertainty that needs post-merge confirmation. **If a runner encounters a `schema_caveat`, the metric pair should be treated as informational, not as a parity gate signal**, until the caveat is resolved.

When a caveat resolves, it gets dropped from the YAML. The current seed has all caveats resolved against the cube SQL on `origin/main` as of 2026-04-28 (post PR #4081).

## Owner-on-failure routing

Embedded in each entry. Mapping:

- **peter** — extraction logic, pricing waterfall, cube SQL bugs.
- **bolton** — semantic / grain / dim alignment (artemis_protocol_id, asset_class SCD2, label resolution).
- Pairs (`peter + bolton`) — metrics where both flavors of bug are plausible (supply, holder counts, entity-grain).

The synthesis layer (Lumbergh) routes from the parity-runner output to the right worker.

## Skill design hint

A `parity-check` Claude Skill could take this YAML as input, accept `(metric_name, chain, date_range)` as args, and:

1. Look up the metric_pair entry.
2. Substitute placeholders.
3. Run both queries against Snowflake (read-only).
4. Compare with the per-metric tolerance.
5. Return PASS / WARN / FAIL + `(legacy_value, nextgen_value, abs_diff, rel_diff)`.
6. On FAIL, surface `owner_on_failure` as the recommended escalation target.

The skill should refuse to run a metric pair whose `schema_caveat` is unresolved (or treat the result as informational).

## Coverage and extension

Current seed: **21 metric pairs** total — 17 stablecoin canonical metrics + 2 entity-grain anchors (Tether-Ethereum, Circle-Ethereum) as proof-of-pattern + 2 CEX-flow nextgen-only sanity entries (cex_deposit_volume_usd, cex_internal_volume_usd) added post-PR #4125 to surface the formerly-misclassified intra-CEX traffic. The 17 stablecoin canonical metrics break down as: 3 transfer_volume variants (all / p2p / artemis) + 1 daily_txns + 1 dau + 1 unique_receivers + 1 unique_active_addresses + 2 supply (all + p2p) + 2 tokenholder_count (all + p2p) + 1 mint_volume_usd + 1 burn_volume_usd + 3 fees (total / avg / median) + 1 artemis_dau = 17.

Extension to the full 31 catalog rows (`metric_catalog_seed.csv`) and the remaining top-10 EZ entities (Paxos, MakerDAO, FraxFinance, PayPal-PYUSD, BinanceUSD, FirstDigital, Ondo, Sky) is mechanical — swap the legacy contract-address filter and the `artemis_protocol_id` filter, inherit the tolerance pattern from the closest existing entry. Confirmation needed from Bolton on the canonical id-set in `dim_entity` / `gold_protocol_contracts` before adding the remaining entities.
