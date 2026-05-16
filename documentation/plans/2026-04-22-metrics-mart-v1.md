# Metrics Mart v1 — Implementation Plan
Date: 2026-04-22 (DIRECT-EVERYWHERE pivot: 2026-04-23 11:17 UTC)
Status: Ratified by Chris 2026-04-22 + A1–A3 ratified 2026-04-23 + A4 revised + A5 ratified 2026-04-23 11:17 UTC
Authors: Lumbergh (synthesis + plan), Peter (dbt), Bolton (semantics), Slydell (cost), Joanna (consumer)
Target repo: Artemis-xyz/dbt → `documentation/plans/2026-04-22-metrics-mart-v1.md`

## §UPDATE — Metrics restructure rename (2026-05-15)

This plan is **frozen historical** — names referenced below predate the P2 metrics restructure. Per Chris OQa+OQg ratify (tg 4098, "Send it all please"), 28 metrics models were renamed/moved:

- **EVM cubes**: `agg_<period>_token_*` → `agg_<period>_evm_token_*`; moved from `models/metrics/cubes/` → `models/metrics/evm/cubes/`
- **Parity siblings**: `parity_agg_daily_token_*` → `parity_agg_daily_evm_token_*`; moved from `models/metrics/parity/` → `models/metrics/evm/parity/`
- **P2P view**: `vw_p2p_transfer_metrics` → `vw_evm_p2p_transfer_metrics`; moved from `models/metrics/p2p/` → `models/metrics/evm/`
- **`dim_metric_catalog`** unchanged (per OQf); moved from `models/metrics/` → `models/metrics/shared/`
- **Per-VM cubes** (svm/movevm/nearvm/tvm/xrpl) moved from `models/metrics/cubes/` → `models/metrics/<vm>/cubes/` — **no rename** (already conformant)
- **Breakdowns** kept short names; only EVM cube and parity families got the `_evm_` infix

Snowflake table names (cube `alias=`) followed the same transform: `DAILY_TOKEN_SUPPLY` → `DAILY_EVM_TOKEN_SUPPLY`, etc. P1 ratified the per-VM Dagster group keys (PR #4620 + #4643); P2 — this rename — landed in `bolton/metrics-restructure-p2-moves-renames` and closes the restructure.

When reading the rest of this plan, mentally substitute the new names. The architectural decisions (DIRECT-EVERYWHERE, thin-mart-on-fat-views, one cube family + semantic layer, A1–A5 ratifications, parity sibling pattern) remain authoritative — only the names changed.

## §UPDATE — Metrics-database graduation, Option C (2026-05-15)

Per Chris ratify Option C (tg 4182), the P2 metrics restructure landed `CORE.METRICS.DAILY_EVM_TOKEN_*` as the FQN shape — single shared schema with the `_EVM_` infix in the table name. That shape was the divergent one in the codebase vs the canonical per-chain `GOLD.<chain>.fact_blocks` pattern. **The naming PR (peter/metrics-db-migration-option-c) graduates metrics to a dedicated `METRICS` database with per-VM schemas:**

- EVM cubes / parity / breakdowns / p2p view → `METRICS.EVM.<table>` (table name strips the `_evm_` infix via `alias=`)
- Per-VM cubes (svm/movevm/nearvm/tvm/xrpl) → `METRICS.<VM>.<table>`
- `dim_metric_catalog` → `METRICS.SHARED.dim_metric_catalog`

dbt MODEL names retain the `_<vm>_` infix (e.g. `agg_daily_evm_token_supply`) for dbt-side global uniqueness — the same discipline as `gold_ethereum_blocks` + `alias="fact_blocks"`. Synthesis + lens docs: `~/farm-artemis-data/lumbergh/planning/2026-05-15-metrics-tier-naming-{synthesis,peter,bolton,slydell,samir}.md`. Slydell coordinates Snowflake DDL (`CREATE DATABASE METRICS` + per-VM schemas + GRANTs) + CTAS atomic batch with the dbt PR merge.

The architectural decisions remain authoritative — only the FQN tier (database + schema) graduated.

## TL;DR

Build the nextgen metrics mart as a **thin mart on fat views** with a **DIRECT-EVERYWHERE** read path (every cube that needs dim-labeled transfer data reads `vw_evm_token_transfers_labeled` directly — single-hop mental model + single-hop detection). A derivation-optimization lane is deferred to a follow-up issue ([#3916](https://github.com/Artemis-xyz/dbt/issues/3916)) so Phase 1 can ship with the cleanest possible architecture + we optimize empirically from observed cost.

**ONE cube family + semantic layer on top** (per Chris 2026-04-23 agnostic-naming extension — supersedes the prior "two families" framing):

- **Agnostic `token_*` cube family** (`agg_daily_token_transfer_metrics`, `_address_metrics`, grain-gap siblings, weekly/monthly rollups, entity-grain cube, `agg_daily_token_supply`, `agg_daily_token_fees`). Schemas are generic; every cube carries `token_asset_class` as a dim column resolved from `gold_protocol_contracts`. **v1 ships with a cheat filter `WHERE token_asset_class = 'stablecoin'` applied at build time** to scope delivery to the legacy-parity target. Phase 3+ drops the cheat filter to expand asset-class coverage (governance tokens, RWA, yield-bearing, etc.); detection bridges handle retroactive backfill at that time. Supply + fees cubes follow the same cheat-filter + agnostic-schema pattern — stablecoin semantic is carried at the CONSUMER layer (dim_metric_catalog rows like `stablecoin_supply`, `artemis_stablecoin_transfer_volume`), not baked into cube names.
- **Semantic layer on top** (`dim_metric_catalog` + eventual `semantic_models:` yml). This is where stablecoin-scoped metrics (`stablecoin_supply`, `p2p_stablecoin_supply`, `artemis_stablecoin_transfer_volume`, etc.) get defined with their canonical_view + canonical_filter pointing at the generic cube (or the labeled view for artemis branches per §A1). Asset-class-specific semantics never require a new cube — a new catalog row suffices.

Downstream of `vw_evm_token_transfers_labeled` / `vw_evm_address_balances_labeled` / `vw_evm_transactions_labeled`, replacing ~230 legacy per-chain fact files + 13 macros + 25 breakdown tables for stablecoins. Phase 1 (~7 PRs) ships the agnostic transfer + address-grain + grain-gap cubes + `dim_metric_catalog` + 26-chain × 3-branch parity tests + detection bridge. Phase 1.9/1.10 (rollup tail) ships 12 weekly/monthly rollup siblings + 1 entity-grain cube. Phase 2 (~3 PRs) ships the stablecoin-specific supply + fees cubes after the VW_ADDRESS_BALANCES_LABELED schema fix lands. Phase 3 (AS_OF + sybil + cheat-filter drop) is dependency-gated. Steady-state cost: **~$3,800/yr Phase 1+2 total** (DIRECT-EVERYWHERE: A4 revised + A5 ratified 2026-04-23 11:17 UTC; Slydell EXPLAIN-based measurement 2026-04-22). Chris's explicit tradeoff: "OK with cost starting higher and optimizing later" — derivation-optimization follow-up at [#3916](https://github.com/Artemis-xyz/dbt/issues/3916). Ratified by Chris on the 7-question register (2026-04-22) + A1–A5 architectural locks (2026-04-23); phase sequence locked.

**Consumer impact at v1 ship: ZERO.** v1 ships in parallel with the legacy `AGG_DAILY_STABLECOIN_BREAKDOWN_*` family and 122 protocol `EZ_*_METRICS` tables. There is no backwards-compat aliasing in scope (per Q4 ratification) AND no legacy decommission in scope. Cutover is a separate post-v1 initiative requiring (a) Chris countersign on the §1.7 cutover-gate snapshot, (b) downstream migration plan for the 167 models coupled to `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER`, (c) data-svc adapter cutover for the 122 EZ_* protocol tables. None of these are in v1 scope. Andrew's bi-weeklies, Tether-team support queries, and the customer datashare path all keep working unchanged.

**Known v1 gaps — what's explicitly NOT covered.** See §Known v1 gaps at the bottom of this doc for the full enumeration (receiver-grain address metrics, balances at address grain, AS-OF labels, sybil-filtered DAA, application-grain supply, chain-level DAA, per-token fees, non-EVM, customer datashare path, etc.) with workarounds and phase-dependency where applicable. Consumers reading this plan should treat v1 as stablecoin-family transfer + supply + fees cubes — not a comprehensive metrics surface.

## Background + north star

See `/Users/artemis/farm-artemis-data/lumbergh/planning/2026-04-22-metrics-mart-synthesis.md` for the full synthesis. Short version:

- **Thin mart on fat views** is the ratified thesis. `vw_evm_token_transfers_labeled` already carries `labeled_transfer_type` + `token_asset_class` + entity labels from the SCD2 dim layer — at query time, not at materialization time. The legacy ~230-file pipeline is the pre-`vw_*_labeled` workaround. This initiative retires that workaround.
- **Four lenses converged** on the same shape: Peter (one mart per family, 5-dim grain), Bolton (one cube + semantic yml), Slydell (WIDE mart on LARGE warehouse at $212/yr), Joanna (dim_metric_catalog + 2–3 thin summaries + generated wide views). The synthesis reconciles their naming collisions ("LONG" vs "WIDE" means different things in Peter §3 vs Slydell §3) — resolution: **thin grain + WIDE metric columns** for the cube, with entity-fan-out dims read directly from the labeled view via downstream breakdown views.
- **Legacy has three cube families**, not one: transfers (event-grain), supply (balance-grain), fees (transaction-grain). APY is a fourth out-of-scope family. Do not fold them together.
- **Existing scaffold is architecturally sound, wrong-grained.** `nextgen_dbt/models/metrics/cubes/agg_daily_token_transfer_metrics.sql` has the right config shape (incremental + MERGE + `metric_hash` + `value_hash` + `cluster_by(block_date, artemis_chain_id)`); its defect is a 10-dim grain that pre-aggregates finer than any breakdown view needs. Disabled in PR #3200 (merged 2026-03-11) pending labeled-views completion — which is now done. Unblock + collapse grain.

Source lens docs:
- Peter — `/Users/artemis/farm-artemis-data/peter/planning/2026-04-22-metrics-mart-dbt-design.md`
- Bolton — `/Users/artemis/farm-artemis-data/bolton/planning/2026-04-22-nextgen-metrics-mart-semantic.md`
- Slydell — `/Users/artemis/farm-artemis-data/slydell/planning/2026-04-22-metrics-mart-cost-research.md`
- Joanna — `/Users/artemis/farm-artemis-data/joanna/planning/2026-04-22-metrics-mart-consumer-lens.md`

## Architecture (ratified)

### One agnostic cube family + semantic layer

**Single `token_*` cube family.** Generic schemas across transfer / supply / fees; `token_asset_class` carried as a dim column on every cube, resolved at build time from `gold_protocol_contracts`. Every cube applies the v1 cheat filter `WHERE token_asset_class = 'stablecoin'` at build time. Phase 3+ drops the filter to expand coverage; detection bridges (§1.4) handle retroactive backfill when the filter is dropped. Asset-class-specific semantics (stablecoin_supply, artemis_stablecoin_transfer_volume, etc.) live ONLY at the semantic layer — they're catalog rows defined against these generic cubes, not separate cube families. Cubes:

```
CORE.METRICS.AGG_DAILY_TOKEN_TRANSFER_METRICS                   (Phase 1.1)
CORE.METRICS.AGG_DAILY_TOKEN_ADDRESS_METRICS                   (Phase 1.2)
CORE.METRICS.AGG_DAILY_TOKEN_METRICS_CHAIN_TOKEN               (Phase 1.3)
CORE.METRICS.AGG_DAILY_TOKEN_METRICS_CHAIN                     (Phase 1.3)
CORE.METRICS.AGG_DAILY_TOKEN_METRICS_CHAIN_TRANSFER_TYPE       (Phase 1.3, A2)
CORE.METRICS.AGG_DAILY_TOKEN_METRICS_SYMBOL_TRANSFER_TYPE      (Phase 1.3, A2)
CORE.METRICS.AGG_DAILY_TOKEN_METRICS_SYMBOL                    (Phase 1.3, A2)
CORE.METRICS.AGG_WEEKLY_TOKEN_TRANSFER_METRICS + 5 siblings    (Phase 1.9, A2)
CORE.METRICS.AGG_MONTHLY_TOKEN_TRANSFER_METRICS + 5 siblings   (Phase 1.9, A2)
CORE.METRICS.AGG_DAILY_TOKEN_METRICS_BY_ENTITY                 (Phase 1.10, A3)
CORE.METRICS.AGG_DAILY_TOKEN_SUPPLY                             (Phase 2.2, blocked on 2.1)
CORE.METRICS.AGG_DAILY_TOKEN_FEES                               (Phase 2.3)
```

**Semantic layer** (`dim_metric_catalog` + eventual `semantic_models:` yml). Where asset-class-specific metrics are DEFINED against generic cubes — stablecoin_supply, p2p_stablecoin_supply, stablecoin_tokenholder_count, artemis_stablecoin_transfer_volume, mint_volume_usd, etc. canonical_view points at the relevant cube (or labeled view for artemis-branch per §A1); canonical_filter carries the asset-class + semantic predicate. Adding a new asset-class flavor of an existing metric family (e.g., governance_supply) = add a catalog row, NOT a new cube.

**Dimension registry:**
```
CORE.METRICS.DIM_METRIC_CATALOG                                (Phase 1.5)
```

**Folder structure (ratified 2026-04-23, end-state):**
- `nextgen_dbt/models/metrics/cubes/` — agnostic `token_*` cubes (incremental materialization) + shared contract (`schema.yml`) + agnostic + asset-class-specific semantic docs. Asset-class-specific semantic docs live here with filename prefix (`__stablecoin_metric_branches.md`, and future `__governance_metric_branches.md`, `__rwa_metric_branches.md`, etc.). Dedicated asset-class subfolders created only when multiple docs per asset class justify one.
- `nextgen_dbt/models/metrics/breakdowns/` — consumer-facing slice views (view materialization) + their schema.yml.
- `nextgen_dbt/models/metrics/dim_metric_catalog.sql` + `seeds/metric_catalog_seed.csv` stay at the metrics root (cross-family discoverability entry point).

### View layer (no new materialization)

Two read-paths, both explicit, both documented in the metrics CLAUDE.md (Phase 2.4):

- **Thin slice → reads the cube**: `vw_stablecoin_breakdown_{chain,symbol,transfer_type}` GROUP BY on thin grain, filtering to `token_asset_class='stablecoin'` (redundant in v1 since the cube is cheat-filtered, but explicit so the view keeps working when the cube expands). Fast.
- **Thick slice → reads the labeled view directly**: `vw_stablecoin_breakdown_{application,category,sub_category}` filter to `token_asset_class='stablecoin'` at query time. Pays EOA double-join cost — belongs on LARGE warehouse per Slydell §5.

**Naming stays `vw_stablecoin_breakdown_*` for v1** — these views are the consumer-surface for stablecoin metrics specifically. Future governance/RWA breakdown views copy-paste the file + swap the `token_asset_class` filter (e.g. `vw_governance_breakdown_chain.sql` filters to `token_asset_class='governance_token'`). The filter-in-view pattern keeps per-asset-class consumer surfaces legible; the underlying agnostic cube is shared.

Rollups (weekly, monthly) are **materialized as sibling cubes** at weekly/monthly grain (see §1.9), following Bolton rollup-SQL discipline (SUM for additive metrics; `COUNT(DISTINCT)` fresh on the labeled view for distinct-count metrics). Ratified 2026-04-23 per Review-pass §A2.

### Grain (ratified per Q6c)

```
AGG_DAILY_TOKEN_TRANSFER_METRICS
  (block_date, artemis_chain_id, contract_address, token_symbol, labeled_transfer_type)

AGG_DAILY_TOKEN_ADDRESS_METRICS
  (block_date, artemis_chain_id, from_address, contract_address, token_symbol, labeled_transfer_type)

AGG_DAILY_TOKEN_SUPPLY
  (block_date, artemis_chain_id, contract_address, token_symbol)

AGG_DAILY_TOKEN_FEES
  (block_date, artemis_chain_id)
```

`unique_senders` is correct at each cube's grain. Cross-cube or cross-grain DAU composition is NOT allowed; if a consumer needs it, they add a cube (Q6c: "many of these cube assets, we're deleting like 500 tables"). This surfaces the legacy silent-overcount bug as a test failure rather than a shipped metric.

### Warehouse policy (ratified per Q3)

| Cube | Incremental | Full-refresh |
|---|---|---|
| AGG_DAILY_TOKEN_TRANSFER_METRICS | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_ADDRESS_METRICS | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_METRICS_CHAIN_TOKEN ¹ | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_METRICS_CHAIN ¹ | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_METRICS_CHAIN_TRANSFER_TYPE ¹ | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_METRICS_SYMBOL_TRANSFER_TYPE ¹ | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_METRICS_SYMBOL ¹ | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_WEEKLY_TOKEN_TRANSFER_METRICS + AGG_WEEKLY_TOKEN_METRICS_* (×6 siblings) ² | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_MONTHLY_TOKEN_TRANSFER_METRICS + AGG_MONTHLY_TOKEN_METRICS_* (×6 siblings) ² | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_METRICS_BY_ENTITY ³ | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_SUPPLY | `NEXTGEN_EVM_LARGE` | `NEXTGEN_EVM_4XL` |
| AGG_DAILY_TOKEN_FEES | `NEXTGEN_EVM_MEDIUM` | `NEXTGEN_EVM_LARGE` |

¹ All five chain-grain / symbol-grain cubes read `vw_evm_token_transfers_labeled` DIRECTLY per §A4 revision 2026-04-23 11:17 UTC — NOT derived from `agg_daily_token_address_metrics`. Chris ratified DIRECT over DERIVE for single-hop mental model + single-hop detection semantics. LARGE warehouse required because every labeled-view scan pays the EOA double-join cost (77.9 GB build-side per Slydell §EXPLAIN 2026-04-22). Derivation optimization deferred to [#3916](https://github.com/Artemis-xyz/dbt/issues/3916) pending observed-cost-driven prioritization.

² Twelve weekly + monthly rollup cubes per A2 ratification 2026-04-23. A5 ratification 2026-04-23 11:17 UTC: rollup cubes read labeled view DIRECTLY for distinct-count metrics (`unique_senders`/`unique_receivers`) per Bolton rollup-SQL discipline; additive metrics continue to SUM from the daily sibling cube (cheap, avoids full-week labeled scans). LARGE warehouse required because every distinct-count recompute hits the EOA double-join on the labeled view at 49-day (weekly) or 92-day (monthly) window scale.

³ Entity-grain cube per A3 ratification 2026-04-23. Reads `vw_evm_token_transfers_labeled` JOIN `gold_protocol_contracts` directly — cross-entity `unique_senders` dedup requires fresh labeled-view scan (a sender active under USDC + USDP both mapping to `circle` must count as 1, not 2). Sourced by the §2.5 `EZ_*_METRICS` generator.

LARGE is required for any cube touching `vw_evm_*_labeled` due to EOA_ADDRESSES (38.96 GB per join side, 77.9 GB double-join — Slydell §EXPLAIN 2026-04-22) — MEDIUM (64 GB RAM) spills, measured 218s vs ~25–50s on LARGE (Slydell §2b, §5). Fees cube reads transactions labeled directly but aggregates at chain grain without distinct-address counts, so MEDIUM is sufficient for that one.

`NEXTGEN_EVM_4XL` (~512 GB RAM) is the full-refresh tier for every cube reading `vw_evm_token_transfers_labeled` or `vw_evm_address_balances_labeled`. Sized to fit the all-chains all-time CTAS over the stablecoin-filtered labeled view in RAM without local spill — `NEXTGEN_EVM_2XL` (~256 GB RAM) is undersized for that working set and spills heavily (6.91 TB local-spill measured on the first Wave 1 full-refresh). 4XL credits-per-hour are higher than 2XL but eliminating spill compresses wall-clock so the net credit cost is comparable or lower. Canonical sizing rationale lives as a comment block on `agg_daily_token_transfer_metrics.sql`; the fees cube remains on LARGE full-refresh because its chain-grain aggregate has no distinct-address recompute.

Full-refresh always guarded by `allow_full_refresh_<family>_metrics` var per core/evm pattern.

### Freshness discipline (Joanna §6)

Every cube carries: `computed_at TIMESTAMP_NTZ`, `data_through_date DATE`, `last_loaded_at TIMESTAMP_NTZ`. Selectable by analysts, not alert-only. Backfill state is encoded as `is_backfill_in_progress BOOLEAN` on the cube's latest-row (Phase 1.6).

## Phase 1 — v1 agnostic transfer-metrics family (stablecoin cheat-filtered)

**Architecture:** asset-class-agnostic cube skeletons with a `WHERE token_asset_class = 'stablecoin'` cheat filter at build time. Detection bridges carry the retroactive-backfill mechanism for the day the filter is dropped. Phase 2 adds the stablecoin-specific semantic cubes (supply, fees). Phase 3+ drops the cheat filter + expands to additional asset classes.

PR sequence, one model per PR, fastest-to-slowest path to green:

```
PR 1.5 dim_metric_catalog                  (zero upstream deps, land first)
PR 1.8 address-label view chaining fix     (quick per Chris, unblocks labeled reads)
PR 1.1 agg_daily_token_transfer_metrics        (enable + grain fix + warehouse bump + freshness)
PR 1.4 detection bridge asset_class        (layered on 1.1)
PR 1.2 agg_daily_token_address_metrics (new, depends on 1.1 patterns)
PR 1.6 freshness-column extension          (rolled into 1.1 + 1.2, bookkeeping PR if stragglers)
PR 1.3 multiple thin cubes for unique_senders (scoped as the two above + any Q6c additions)
PR 1.7 parity-test expansion to 26 chains × 3 branches  (last — gates Phase 1 close)
```

### 1.1 Enable existing `agg_daily_token_transfer_metrics` with corrections

**Owner:** Peter (dbt modeling). **Bolton reviews** for semantic contract + column docs.

**Files modified / renamed:**
- **RENAME** (git mv): `nextgen_dbt/models/metrics/cubes/agg_daily_stablecoin_metrics.sql` → `nextgen_dbt/models/metrics/cubes/agg_daily_token_transfer_metrics.sql`. The existing scaffold (disabled per PR #3200) lives at the old path; the agnostic-family rename is part of this PR. Update any stale `ref()` targets in breakdown views + tests in the same commit. Enable, collapse grain, add freshness columns, bump warehouse, rewrite SQL per the skeleton below.
- `nextgen_dbt/models/metrics/cubes/schema.yml` — update column contract for collapsed grain (with explicit `data_type:` per column — required by `contract={"enforced": true}`; pattern in `nextgen_dbt/models/dimensions/coingecko/token_prices/gold/schema.yml`).
- `nextgen_dbt/models/metrics/cubes/__stablecoin_metric_branches.md` — NEW doc block file for `stablecoin_branch_all` / `stablecoin_branch_p2p` / `stablecoin_branch_artemis` definitions (Bolton §2e). Lives in `cubes/` with an asset-class-prefixed filename so future `__governance_metric_branches.md`, `__rwa_metric_branches.md`, etc. can slot in as siblings without per-asset-class folders.
- `nextgen_dbt/models/metrics/cubes/__supply_impact_metrics.md` — NEW doc block file with `mint_volume_doc`, `burn_volume_doc`, `release_volume_doc`, `deposit_volume_doc` (referenced from this cube's schema.yml — see "Doc blocks for nextgen-only columns" below).
- `nextgen_dbt/dbt_project.yml` — add `vars: allow_full_refresh_token_transfer_metrics: false`.
- `nextgen_dbt/macros/utils/log_run_configuration.sql` — add log line for new `allow_full_refresh_token_transfer_metrics` var (Porter I4).

**COMPANION PR — `gokustats-back-end`:**
The new `allow_full_refresh_token_transfer_metrics` var requires Dagster wiring before operators can set it through the standard job mechanism. Mirror the existing `allow_full_refresh_evm_decoded_events` wiring:
- `gokustats-back-end/artemis_dagster/resources/__init__.py` — add `allow_full_refresh_token_transfer_metrics: Optional[bool] = None` field on `NextgenDbtConfig`.
- `gokustats-back-end/artemis_dagster/dbt_assets/snowflake_nextgen.py` — add conditional `vars_dict["allow_full_refresh_token_transfer_metrics"] = ...` passthrough.
- Companion PR opened against `Artemis-xyz/gokustats-back-end`, references this dbt PR; both merge as a pair.

**Config block (the ratified shape):**

```python
{{ config(
    alias="daily_token_transfer_metrics",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(get_lookback_days(), 'block_date')    # 7-day default per Slydell §6 Cliff #2; get_lookback_days() preserves --vars lookback_days override per nextgen convention
    ],
    cluster_by=["block_date", "artemis_chain_id"],
    snowflake_warehouse=warehouse_size,
    pre_hook=[
        dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL'),
        # NOTE: dynamic_warehouse_prehook macro arg 1 = "default + test_mode warehouse", arg 2 = "full-refresh warehouse".
        # Under target='dev' with test_mode=true, the prehook selects arg 1 (LARGE here) — intentional for this cube because
        # the labeled-view scan requires LARGE regardless of run mode (EOA double-join spill on MEDIUM per Slydell §EXPLAIN).
        # bridge pre-hook ships as no-op in PR 1.1; activated in PR 1.4 — see §1.4 for the actual mechanism (execute-block, not pre-hook)
    ],
    full_refresh=var("allow_full_refresh_token_transfer_metrics", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}
```

**Strategy note (PR 1.4 amendment, 2026-04-23):** `incremental_strategy="delete+insert"` (was `merge` in PR 1.1). Reason: the §1.4 bridge creates a session TEMP TABLE via `run_query` and references it unqualified in the CTE filter. dbt-snowflake's `merge` staging emits `CREATE OR REPLACE TEMPORARY VIEW <target_schema>.<target>__dbt_tmp` (fully-qualified to the target schema) — Snowflake resolves the unqualified bridge ref inside the view body against `<target_schema>` rather than the session's default schema where the bridge lives, producing `Object does not exist` errors. `delete+insert` emits a `CREATE OR REPLACE TEMPORARY TABLE` that resolves unqualified refs at execution time against the session schema — the pattern `fact_evm_token_transfers` and the SVM bronze stablecoin consumers already use. The semantic is identical under `unique_key=metric_hash`: DELETE matching rows, then INSERT. Pred filter scope ("expand MATCH scope to include historical dates for detected contracts") is preserved — delete+insert's `<pred_filter>` rides on the DELETE WHERE clause.

**Grain (collapsed from 10 dims → 5 dims per Peter §8 revision):**

Display grain (schema.yml + `dbt_utils.unique_combination_of_columns` test):
```
(block_date, artemis_chain_id, contract_address, token_symbol, labeled_transfer_type)
```

Hash-key tuple (input to `metric_hash` formula below):
```
(block_date, artemis_chain_id, contract_address, token_asset_class, labeled_transfer_type)
```

Dropped: `from_application_id`, `from_category_id`, `from_sub_category_id`, `to_application_id`, `to_category_id`, `to_sub_category_id`. Entity-fan-out breakdowns read directly from `vw_evm_token_transfers_labeled`.

**Display-grain vs hash-key tuple (per Bolton I6 + Bolton SA9):** `token_symbol` is the display column consumers query against; `token_asset_class` is the physical identity column inside the `metric_hash`. These differ because (a) `token_symbol` is an SCD2-resolvable display column — including it in the hash would cause a symbol-correction rename to silently double historical rows; (b) `token_asset_class` is the denormalized dim-classification column pinned to `'stablecoin'` by the v1 cheat filter (a constant in v1, a genuine discriminator when the cheat filter drops). The `dbt_utils.unique_combination_of_columns` test on the display grain passes because `(chain, contract)` 1:1-maps to a single `token_symbol` at build time. The `unique` test on `metric_hash` passes because the hash-key tuple uniquely identifies each row. Both grains must be documented in schema.yml with a cross-reference note.

**Hash versioning (per Bolton SA1, forward-looking):** adding or removing ANY column in the hash-key tuple is a hard-fork event — all historical rows get new `metric_hash` values and the MERGE `unique_key=metric_hash` can no longer match existing rows, producing silent duplicates until a `--full-refresh`. PRs that change the hash-key tuple MUST (a) bump a `-- metric_hash_version: v<N>` comment at the top of the cube's SQL, (b) set `allow_full_refresh_<cube>=true` in the PR body with Chris sign-off, (c) document the hash formula before+after in the PR description. Governance doc lives in `nextgen_dbt/models/metrics/CLAUDE.md` (§2.4).

**Metric columns:**
- `transfer_volume_usd` FLOAT, `transfer_volume_native` FLOAT
- `transfer_count` NUMBER(38,0), `unique_transactions` NUMBER(38,0)
- `unique_senders` NUMBER(38,0), `unique_receivers` NUMBER(38,0)
- `mint_volume_usd/native`, `burn_volume_usd/native`, `release_volume_usd/native`, `deposit_volume_usd/native` (all FLOAT)

**Technical columns** (populated via SELECT clause — note that Snowflake `DEFAULT <expr>` does NOT fire on dbt MERGE because the INSERT clause always lists every column from the staging SELECT):
- `metric_hash` VARCHAR — PK. Formula:
  ```sql
  md5(concat_ws('|',
      coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
      coalesce(artemis_chain_id, ''),
      coalesce(lower(contract_address), ''),
      coalesce(token_asset_class, ''),
      coalesce(labeled_transfer_type, '')
  )) as metric_hash
  ```
  Convention: every concat_ws arg wrapped in `coalesce(col::varchar, '')` to avoid (a) NULL propagation via `||` (md5(NULL)=NULL → unique_key violation) and (b) `concat_ws` silent NULL-skip (would collapse grains where one column is NULL). Pattern matches `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql:108+`. `lower(contract_address)` matches the address-canonicalization in the enriched view join (`vw_evm_token_transfers_enriched.sql:99`). `token_symbol` is NOT in the hash — see Bolton I6: token_symbol is a display column from the SCD2 dim's current row; including it in the grain causes a symbol-correction to silently double historical rows. Hashed over the 4 immutable grain columns only; `token_symbol` rides as a display-only output.
- `value_hash` VARCHAR — `md5(concat_ws('|', coalesce(<each_metric>::varchar, '0'), ...))` — detects when same-grain metric values changed.
- `computed_at` TIMESTAMP_NTZ — populated as `current_timestamp::timestamp_ntz as computed_at` in the model SELECT clause (NOT a column DEFAULT).
- `data_through_date` DATE — populated as `block_date as data_through_date` (or the max(block_date) reflected in this row during backfill).
- `last_loaded_at` TIMESTAMP_NTZ — populated as `current_timestamp::timestamp_ntz as last_loaded_at` in the SELECT clause.
- `is_backfill_in_progress` BOOLEAN — populated via parse-time Jinja:
  ```sql
  {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
  ```
  Captures whether the current invocation is a full-refresh; single-pass, no post-hook UPDATE needed.

**Doc blocks for nextgen-only columns (lands in Phase 1.1, not Phase 2.2 — Bolton I3):**
File `nextgen_dbt/models/metrics/cubes/__supply_impact_metrics.md` ships in this PR with four doc blocks, referenced from this cube's schema.yml column entries and reused by the supply cube in §2.2:
- `mint_volume_doc` — "USD sum of transfers where `is_supply_increase_mint = TRUE`. New supply created via protocol mint (not bridge)."
- `burn_volume_doc` — "USD sum of transfers where `is_supply_decrease_burn = TRUE`. Supply destroyed via protocol burn."
- `release_volume_doc` — "USD sum of transfers where `is_supply_increase_release = TRUE`. Supply entering circulation via treasury / bridge outflow."
- `deposit_volume_doc` — "USD sum of transfers where `is_supply_decrease_deposit = TRUE`. Supply leaving circulation via treasury / bridge inflow."

**Schema.yml `data_type:` per column (required by `contract={"enforced": true}` — Porter B5):**
| Column | data_type |
|---|---|
| `block_date` | `date` |
| `artemis_chain_id` | `varchar` |
| `contract_address` | `varchar` |
| `token_symbol` | `varchar` |
| `token_asset_class` | `varchar` (denormalized from `gold_protocol_contracts`; NOT NULL; v1 pinned to `'stablecoin'` via cheat filter) |
| `labeled_transfer_type` | `varchar` |
| `transfer_volume_usd`, `transfer_volume_native`, `mint_volume_usd`, `mint_volume_native`, `burn_volume_usd`, `burn_volume_native`, `release_volume_usd`, `release_volume_native`, `deposit_volume_usd`, `deposit_volume_native` | `float` |
| `transfer_count`, `unique_transactions`, `unique_senders`, `unique_receivers` | `number(38,0)` |
| `metric_hash`, `value_hash` | `varchar` |
| `computed_at`, `last_loaded_at` | `timestamp_ntz` |
| `data_through_date` | `date` |
| `is_backfill_in_progress` | `boolean` |

**V1 CHEAT FILTER (asset-class scoping):** the agnostic schema is designed to eventually carry all token asset classes (stablecoin, governance_token, rwa, yield_bearing, etc.). For v1 delivery, build-time SQL includes `WHERE tt.token_asset_class = 'stablecoin'` to scope the universe to stablecoins only. **Mid-build vs cross-build SCD2 consistency (per Bolton SA3):** the cheat filter reads `gold_protocol_contracts.asset_class` via the labeled view's join. Mid-build consistency is guaranteed by Snowflake read isolation within the CTAS scan. Cross-build consistency is NOT — if a contract's `asset_class` flips between two consecutive cube builds, contract membership in the cube universe shifts at the build boundary; the detection bridge (§1.4) handles newly-in-scope contracts for the post-flip build. Documented as a semantic note in schema.yml for the `token_asset_class` column. Explicit skeleton:

```sql
WITH stablecoin_transfers AS (
    SELECT *
    FROM {{ ref('vw_evm_token_transfers_labeled') }}
    WHERE {{ build_date_cte_filter('block_date', lookback_days) }}
      AND token_asset_class = 'stablecoin'  -- V1 CHEAT FILTER
      -- Remove in Phase 3+ to expand asset-class coverage; invoke detection
      -- bridge (see §1.4) to backfill contracts newly in-scope after the
      -- cheat filter is dropped. Dropping the filter is a production event
      -- gated by Chris sign-off + allow_full_refresh_token_transfer_metrics
      -- full-refresh on the affected cubes.
)
SELECT
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,  -- denormalized dim column, always 'stablecoin' in v1
    labeled_transfer_type,
    ... metric columns ...
FROM stablecoin_transfers
GROUP BY 1, 2, 3, 4, 5, 6, 7
```

`token_asset_class` is a dim column on the cube (denormalized from `gold_protocol_contracts` via the labeled view's existing join on `contract_address`), a grain column in the `metric_hash` formula, and appears in schema.yml with `data_type: varchar`. In v1 it's pinned to `'stablecoin'` by the cheat filter — but it IS there, ready to carry additional values when the filter drops.

**Autodetection (Peter §4):** zero hardcoded chain or contract lists. Use **positional GROUP BY (`group by 1, 2, 3, 4, 5, 6, 7`)** to match nextgen convention — the existing scaffold at `agg_daily_token_transfer_metrics.sql:79` uses positional, and core/evm models follow the same. `GROUP BY ALL` was in the initial spec but was changed to positional after Peter I3 confirmed `GROUP BY ALL` has zero precedent in `nextgen_dbt/`. Adding a stablecoin = dim update; mart picks it up in the 7-day lookback via the cheat filter. Adding a whole NEW asset class (e.g. `governance_token`) requires dropping the cheat filter + the detection-bridge + full-refresh flow documented in §"Expansion path."

**Tests (in `schema.yml`):**
- `unique` on `metric_hash`
- `not_null` on all grain columns + `metric_hash` + `value_hash`
- `dbt_utils.unique_combination_of_columns` on the 5-dim display grain tuple (Bolton §5d)
- `dbt_utils.expression_is_true`: `transfer_volume_usd >= 0`
- `dbt_utils.expression_is_true`: `mint_volume_usd = 0 OR labeled_transfer_type IN ('mint','bridge_transfer')`
- `dbt_utils.expression_is_true` (per Bolton SA5 supply-flags exclusivity): `release_volume_usd = 0 OR is_supply_increase_release = TRUE` (self-documenting). If chain-specific semantics show `is_supply_increase_mint AND is_supply_increase_release` can both be TRUE for the same transfer, add a doc block on the 4 supply-impact columns explicitly warning consumers NOT to sum them without first verifying flag exclusivity for their chain + transfer context; do NOT enforce the exclusivity invariant as a blocker test.
- `accepted_values` on `labeled_transfer_type` (per Bolton SA6 cross-reference to §Known v1 gaps item 9): canonical 14-value enum = `[p2p, cex_deposit, cex_withdrawal, cex_internal, defi_deposit, defi_withdrawal, defi_internal, bridge_transfer, mint, burn, contract_to_contract, wallet_to_contract, contract_to_wallet, uncategorized]` — 11 mainline values + 2 intra-category internals (`cex_internal`, `defi_internal`) + 1 else-branch tripwire (`uncategorized`, expected empty in steady state). Source-of-truth: `macros/evm/classify_labeled_transfer_type.sql`. `severity: warn` (allows enum drift to surface without blocking builds — any 15th value should trigger the §Known v1 gaps item 9 review). Apply identically to every cube carrying `labeled_transfer_type` as a grain (all 7 daily cubes + 12 rollup cubes + entity cube = 20 cubes). PR #4111 widened the original 11-value list after the pre-Wave-1 Dagster run surfaced 661 `defi_internal` rows on the transfer cube + 34334 on the address cube as legitimate intra-DeFi flows — the §Known v1 gaps item 9 review concluded all three additions reflect real macro output, not classification drift.
- ~~`relationships`: `token_symbol` → `gold_protocol_contracts.token_symbol`~~ — DROPPED in PR #4111 per Bolton I6: `token_symbol` is a display column sourced from the CoinGecko price feed (`symbols` field, lowercased — e.g. 'usdt'), not an FK. The dim's `token_symbol` is case-preserved upstream ('USDT') with a ~20-symbol secondary coverage gap, so a relationships test was structurally guaranteed to fail or warn. Use `contract_address + chain` for FK joins to `gold_protocol_contracts`. Periodic price-feed ↔ dim symbol audit replacement is tracked separately at #4122 §Item 3. See the column description on `agg_daily_token_transfer_metrics.token_symbol` in `nextgen_dbt/models/metrics/cubes/schema.yml` for full rationale.
- Freshness test via dbt `source_freshness` or equivalent on `data_through_date` — warn at 48h stale, error at 72h.

**Coverage gap documentation (per Porter Stress Test 3 + 8):** v1 coverage = "contracts in `gold_protocol_contracts` with `asset_class='stablecoin'` AND `is_current=TRUE` on the run date." Contracts absent from `gold_protocol_contracts` (new stablecoins not yet ingested) return NULL `token_asset_class` → excluded by `WHERE token_asset_class='stablecoin'`. Silent coverage gap is by design for v1 — new stablecoin onboarding = dim update + detection bridge fires + historical backfill = cube picks up the new contract. Consumers should consult `dim_metric_catalog` + `gold_protocol_contracts` for the canonical v1 stablecoin universe, not assume "all stablecoins on-chain."

**Cost (Slydell §5, §7):**
- Daily incremental on LARGE, 7-day lookback: **~0.055–0.11 credits/day ≈ $40–80/year**.
- Full-refresh on 4XL: **estimate pending Slydell empirical measurement on the first 4XL prod run.** 4XL credits-per-hour ≈ 4× 2XL, but eliminating 2XL's 6.91 TB local spill compresses wall-clock so the net credit cost is comparable or lower than the prior 2XL `~0.8–1.0 credits` envelope. Gated by var.
- Expected row count: **~15k rows/day × 5 years ≈ <30M rows ≈ 18–73 GB**.

**Acceptance criterion:** `dbt run --select agg_daily_token_transfer_metrics` completes on `NEXTGEN_EVM_LARGE` in <90s for incremental. Parity test (§1.7) green on 16 baseline chains at `severity='warn'`. `SELECT data_through_date FROM CORE.METRICS.DAILY_TOKEN_TRANSFER_METRICS ORDER BY data_through_date DESC LIMIT 1` returns yesterday's date after one daily Dagster tick.

### 1.2 Address-grain stablecoin mart

**Status:** implemented in PR 1.2. Inherits the Phase 1.4 detection bridge pattern from PR #3942.

**Owner:** Peter (dbt modeling). **Joanna consulted** on consumer access patterns (cohort, churn, whale tracking).

**Files created:**
- `nextgen_dbt/models/metrics/cubes/agg_daily_token_address_metrics.sql`
- Entry in `nextgen_dbt/models/metrics/cubes/schema.yml` (with explicit `data_type:` per column matching the §1.1 spec, plus `from_address: varchar`).
- Per-chain watermarks appended to `nextgen_dbt/models/registries/int_metadata_recency.sql` under `(dimension_name='stablecoin_contracts', consumer_model='token_address_metrics')` — sibling to the §1.4 token_transfer_metrics rows.

**COMPANION PR — `gokustats-back-end`:** `allow_full_refresh_token_address_metrics` Dagster wiring (same pattern as §1.1's companion).

**Strategy amendment (matches §1.1 as amended by PR #3942):** ships with `incremental_strategy='delete+insert'` + `build_stablecoin_contract_date_pred_filter` rather than the original plan's `merge` + `build_date_pred_filter`. Required for bridge compatibility — `merge`'s `CREATE OR REPLACE TEMPORARY VIEW <target_schema>.<target>__dbt_tmp` staging resolves unqualified bridge refs against the target schema, not the session schema where the bridge temp table lives; `delete+insert`'s `CREATE OR REPLACE TEMPORARY TABLE` resolves at execution time against the session schema. Semantic unchanged: both strategies delete-by-unique-key-match + insert under `unique_key=metric_hash`.

**Config:**
```python
{{ config(
    alias="daily_token_address_metrics",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_stablecoin_contract_date_pred_filter(
            lookback_days,
            '_sc_detected_contracts',
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            start_date=backfill_start_date,
            end_date=backfill_end_date
        )
    ],
    cluster_by=["block_date", "artemis_chain_id", "from_address"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_address_metrics',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=[],
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_address_metrics", false),
    on_schema_change="append_new_columns",
    database="CORE", schema="METRICS", group="metrics",
    tags=["metrics", "stablecoin", "address_grain", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}
```

**Grain:**
```
(block_date, artemis_chain_id, from_address, contract_address, token_asset_class, labeled_transfer_type)
```

Note `token_symbol` is NOT in the grain (Bolton I6, same rationale as §1.1). `token_asset_class` IS in the grain (denormalized from `gold_protocol_contracts`; v1 pinned to `'stablecoin'` via the cheat filter applied at build time). Cluster key leads with `(block_date, artemis_chain_id, from_address)` — whale/cohort queries filter on chain + address frequently.

**V1 cheat filter (same as §1.1):** build-time SQL applies `WHERE token_asset_class = 'stablecoin'` to the labeled view read. Remove in Phase 3+; detection bridge handles retroactive backfill.

**`metric_hash` formula:** same convention as §1.1 — `md5(concat_ws('|', coalesce(to_char(block_date,'YYYY-MM-DD'),''), coalesce(artemis_chain_id,''), coalesce(lower(from_address),''), coalesce(lower(contract_address),''), coalesce(token_asset_class,''), coalesce(labeled_transfer_type,'')))`. Includes `token_asset_class` to match §1.1's precedent (the grain carries it; a non-hashed dim column would risk hash collisions post-cheat-filter-drop). Freshness columns (`computed_at`, `data_through_date`, `last_loaded_at`, `is_backfill_in_progress`) populated via SELECT clause per §1.1.

**Metric columns (one-sided, sender-only):**
- `transfer_volume_usd/native`
- `transfer_count`
- `unique_recipients` NUMBER(38,0)

**Row-count envelope (Peter §6, §3):** ~30–50M rows/day cross-chain. 5-year history full-refresh = ~90–180B rows at worst case — BUT `token_asset_class='stablecoin'` filter prunes to ~10–20% of that, so realistic range is **10–30B rows / ~2–6 TB over 5 years**.

**MERGE-strategy fallback trigger (Peter I5):** dbt's `merge` incremental strategy scales poorly past ~5B rows in the target — Snowflake MATCH cost is O(target_size) per merge. If steady-state target row count exceeds 5B, evaluate switching to `incremental_strategy='delete+insert'` (which prunes via clustering). Operational trigger: daily MERGE runtime > 90s acceptance criterion. Not a v1 change; document as observability target.

**Warehouse + cost sign-off:**
- Daily incremental on LARGE, 7-day lookback: ~30–60s per run, **~0.07–0.13 credits/day ≈ $51–95/year**.
- Full-refresh on 4XL: estimate pending Slydell empirical measurement on the first 4XL prod run. The prior 2XL conservative upper bound (~15–25 credits / $30–50) inflated wall-clock substantially via local spill on the EOA double-join; 4XL fits the working set in RAM, so net credit cost on 4XL is expected at-or-below that envelope despite the 4× credits-per-hour rate. Gated by `allow_full_refresh_token_address_metrics`. If empirical measure on 4XL exceeds 30 credits, defer FR and restrict to incremental-only rebuilds.

**Tests:**
- `unique` + `not_null` on `metric_hash`
- `not_null` on grain columns
- `dbt_utils.unique_combination_of_columns` on grain
- `dbt_utils.expression_is_true`: `transfer_volume_usd >= 0 AND transfer_count > 0`
- `relationships`: `from_address` → `eoa_addresses.address` soft test (warn, because `contract_to_contract` transfer_type has non-EOA from_address)

**Acceptance criterion:** Daily incremental completes in <90s on LARGE. Sample whale-tracking query (`SELECT from_address, SUM(transfer_volume_usd) FROM ... WHERE block_date > CURRENT_DATE-30 AND token_symbol='USDT' GROUP BY from_address ORDER BY 2 DESC LIMIT 100`) returns in <5s on MEDIUM reader warehouse.

### 1.3 Multiple thin cubes for `unique_senders` at consumer-meaningful grains

**Status:** implemented in PR 1.3 (#3965). Inherits the §1.4 detection bridge pattern from PR #3942.

**Owner:** Peter (dbt) with **Joanna consulted** on which grains consumers actually need.

Per ratified Q6c: "if this is the grain people care about this number, lets calculate it there. We can have many of these cube assets, we're deleting like 500 tables." This section enumerates the grains requiring correct `unique_senders` in v1 and confirms each is served by a dedicated cube.

| Consumer grain | Cube | Correctness |
|---|---|---|
| per-chain per-token per-transfer-type daily DAU | `agg_daily_token_transfer_metrics` (§1.1) | `unique_senders` correct at this grain |
| per-chain per-token daily DAU | breakdown view on §1.1 with `GROUP BY chain, symbol` — **WRONG** (sums across transfer_types double-count) | requires NEW cube or semantic-layer measure |
| per-address per-token daily activity | `agg_daily_token_address_metrics` (§1.2) | grain-correct by construction |
| chain-level stablecoin DAU (no token break) | — | requires NEW cube |

**Five additional thin cubes in scope for v1.3 (two original + three grain-gap cubes added per A2 ratification 2026-04-23):**

Chris ratified preemptive materialization of these grain gaps for legacy-parity coverage (A2 = Option B, 2026-04-23). Each cube is correct-at-its-own-grain by construction. No cross-grain DAU composition.

- `agg_daily_token_metrics_chain_token` at grain `(block_date, artemis_chain_id, contract_address, token_asset_class)` — re-computes `unique_senders` fresh at this grain. `token_symbol` is output as a display column from the current SCD2 dim row, not in the grain (per Bolton I6). Row count ~3k/day.
  - **File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_metrics_chain_token.sql`.
- `agg_daily_token_metrics_chain` at grain `(block_date, artemis_chain_id, token_asset_class)` — chain-level totals per asset class; `unique_senders` across all in-scope transfers on that chain that day. Row count ~30/day (v1 stablecoin only; expands post-cheat-filter-drop).
  - **File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_metrics_chain.sql`.
- `agg_daily_token_metrics_chain_transfer_type` at grain `(block_date, artemis_chain_id, token_asset_class, labeled_transfer_type)` — "Ethereum cex-deposit DAU across all in-scope asset classes" shape. Row count ~300/day.
  - **File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_metrics_chain_transfer_type.sql`.
- `agg_daily_token_metrics_symbol_transfer_type` at grain `(block_date, contract_address, token_symbol, token_asset_class, labeled_transfer_type)` — "USDC p2p DAU per chain" shape. `contract_address` included in the grain to disambiguate same-symbol-across-chains. Row count ~500/day.
  - **File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_metrics_symbol_transfer_type.sql`.
- `agg_daily_token_metrics_symbol` at grain `(block_date, contract_address, token_symbol, token_asset_class)` — per-contract daily totals across all transfer types. Row count ~50/day.
  - **File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_metrics_symbol.sql`.

All five cubes carry `token_asset_class` as a dim column and apply the v1 cheat filter `WHERE token_asset_class = 'stablecoin'` at build time (same pattern as §1.1). The grain-gap cube SQL reads `vw_evm_token_transfers_labeled` DIRECTLY per §A4 revision 2026-04-23 11:17 UTC — single-hop, LARGE warehouse (see §Warehouse policy table).

**Chainless symbol-grain cubes — predicate-macro grain hint.** The two symbol-grain cubes (`agg_daily_token_metrics_symbol`, `agg_daily_token_metrics_symbol_transfer_type`) drop `chain` / `artemis_chain_id` at GROUP BY because `contract_address` uniquely identifies a token cross-chain (per Bolton I6). Their target tables therefore have no `chain` column, so the chain-aware predicate macros (`build_chain_date_pred_filter`, `build_chain_date_range_pred_filter`, `build_stablecoin_contract_date_pred_filter`) must suppress the `LOWER(dbt_internal_dest.chain) IN (...)` clauses they would otherwise emit for `fully_backfill_chains` / `only_run_chains` — the cubes pass `target_has_chain_column=false` at the call site. The five chain-bearing cubes (transfer, address, chain, chain_token, chain_transfer_type) inherit the kwarg's default `true` and require no caller change. Chain scope on the chainless cubes is still enforced via the labeled-view CTE (`LOWER(chain) IN (...)`) and via the detection-bridge dim subquery (`prev.chain` filter); only the target-side DELETE predicate has no `chain` column to filter on.

All five follow the same config-block shape as `agg_daily_token_metrics_chain_token` below (direct labeled-view reads ratified via §A4 revision). Each cube's `metric_hash` uses the §1.1 `concat_ws`+`coalesce` convention; schema.yml enforces contract with explicit `data_type:` per column; each requires its own `allow_full_refresh_<cube_name>` var with a gokustats-back-end companion PR. Distinct-count metrics (`unique_senders`, `unique_receivers`) compute fresh via `COUNT(DISTINCT from_address)` / `COUNT(DISTINCT to_address)` against the labeled view at the cube's own grain — mathematically correct because the labeled view carries one row per transfer with both sender and receiver addresses present.

**Source table — §A4 REVISED 2026-04-23 11:17 UTC to DIRECT:** all five grain-gap cubes read `vw_evm_token_transfers_labeled` directly, NOT `agg_daily_token_address_metrics`. Chris's explicit ratification: single-hop mental model + single-hop detection semantics beats multi-hop cost optimization. Derivation optimization deferred to [#3916](https://github.com/Artemis-xyz/dbt/issues/3916). Cost per cube: ~$65/yr (Slydell's direct-path EXPLAIN measurement — 7-day labeled view scan on LARGE ≈ 40s, 0.089 cr/run × 365 × $2).

**Config — `agg_daily_token_metrics_chain_token`:**
```python
{{ config(
    alias="daily_token_metrics_chain_token",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(get_lookback_days(), 'block_date')],
    cluster_by=["block_date", "artemis_chain_id", "contract_address"],
    snowflake_warehouse=warehouse_size,
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    full_refresh=var("allow_full_refresh_token_metrics_chain_token", false),
    on_schema_change="append_new_columns",
    database="CORE", schema="METRICS", group="metrics",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}
```

**Config — `agg_daily_token_metrics_chain`:**
```python
{{ config(
    alias="daily_token_metrics_chain",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(get_lookback_days(), 'block_date')],
    cluster_by=["block_date", "artemis_chain_id"],
    snowflake_warehouse=warehouse_size,
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    full_refresh=var("allow_full_refresh_token_metrics_chain", false),
    on_schema_change="append_new_columns",
    database="CORE", schema="METRICS", group="metrics",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}
```

**Three additional grain-gap cubes instantiate the same config template** — `chain_transfer_type`, `symbol_transfer_type`, `symbol`. Each swaps its own `alias`, `cluster_by` (leading with `block_date` always; second-key matches the cube's non-time grain — e.g. `contract_address` for the symbol-family cubes, `artemis_chain_id` for chain-family), `full_refresh=var("allow_full_refresh_<cube_name>", false)`. Contract enforcement + `on_schema_change` + bridge pre-hook entry identical.

**Hash + freshness:** same convention as §1.1 (concat_ws with coalesce, freshness populated via SELECT). schema.yml entries include explicit `data_type:` per column for all five cubes.

**COMPANION PRs — `gokustats-back-end`:** five new vars (`allow_full_refresh_token_metrics_chain_token`, `_chain`, `_chain_transfer_type`, `_symbol_transfer_type`, `_symbol`) require `NextgenDbtConfig` + `vars_dict` passthrough wiring. One companion PR covering all five.

**Naming discipline:** the grain suffix goes between `agg_daily_token_transfer_metrics` and the family name. Future additions follow same pattern; no one-cube-tries-to-serve-all-grains compromise.

**Tests per cube:** same invariant + parity test battery as §1.1 scaled to each grain. Parity tests at chain-token and chain grain compare against legacy's `stablecoin_breakdown(breakdowns=[chain,symbol])` and `stablecoin_breakdown(breakdowns=[chain])` respectively.

**Acceptance criterion:** three cubes live. Each cube's `unique_senders` is correct at its own grain (validated by a manual cross-check query that computes DAU fresh from `vw_evm_token_transfers_labeled` and matches cube output within tolerance=0 for counts).

### 1.4 Detection bridge for asset_class reclassification

**Status:** implemented for `agg_daily_token_transfer_metrics` in PR 1.4 (see PR list at top) and for `agg_daily_token_address_metrics` in PR 1.2 (sibling watermark `consumer_model='token_address_metrics'`).

**Owner:** Peter (dbt). **Porter reviews** pattern + execute-block correctness. **Samir reviews** registry mechanics + Dagster companion.

Per ratified Q2: "we're already building the bridges, lets do it." Pattern mirrors `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql:71-170` — specifically the execute-block Phase 1b detection that feeds a session temp table. NOT a Snowflake `pre_hook=[...]` — pre-hooks are SQL strings rendered at parse time and cannot call `run_query` to populate a dynamic temp table (Peter B2, Porter B1).

**Macro reuse note:** the SVM PR #3725 shipped three vm-agnostic helpers under svm-biased names: `create_stablecoin_detection_bridge` (the bridge emitter), `run_svm_stablecoin_detection` (watermark lookup + dim scan + rebuild/cap protection + logging + bridge creation), and `build_svm_stablecoin_pred_filter` (pred filter with bridge OR clause). The EVM cube reuses the first two verbatim; the third is insufficient because it doesn't support chain/date-range backfill — PR 1.4 adds a new `build_stablecoin_contract_date_pred_filter` macro that wraps Phase 1.0's `build_chain_date_range_pred_filter` with the bridge OR clause. A follow-up hygiene PR renames `run_svm_stablecoin_detection` → `run_stablecoin_detection` (and `build_svm_stablecoin_pred_filter` → `build_stablecoin_pred_filter`) to match cross-VM usage.

**Mechanism (as implemented):**

1. **Execute-block in model body, BEFORE `{{ config() }}`:** at run time with `is_incremental()=TRUE` AND `flags.WHICH IN ('run','build')` (the `needs_model_build()` guard), the block delegates to `run_svm_stablecoin_detection(consumer_model='token_transfer_metrics', bridge_table_name='_sc_detected_contracts', log_header='TOKEN TRANSFER METRICS')` which (a) reads the mart's watermark from `CORE.REGISTRY.metadata_recency`, (b) queries `{{ ref('gold_protocol_contracts') }}` for contracts whose `asset_class='stablecoin' AND is_current=TRUE` became effective AFTER the watermark **AND whose prior SCD2 version was not already `stablecoin`** — the macro LEFT JOINs `prev` on `prev.effective_end_ts = cur.effective_start_ts` and qualifies `prev IS NULL OR prev.asset_class <> 'stablecoin'`, so cosmetic SCD2 re-stamps (same asset_class, new `effective_start_ts`) do not trigger detection; only genuine additive transitions do (with `>50% dim-rebuild` + `>10K cap` safeguards layered on top), (c) calls `create_stablecoin_detection_bridge('_sc_detected_contracts', fully_backfill_contracts, detected_contracts)` via `run_query` to materialize a session temp table. Gated outer-to-inner by `is_incremental()` → `needs_model_build()` → `enable_stablecoin_detection` (per Peter compile-trace G1.2 fix — use `needs_model_build()` not bare `execute` to prevent detection queries firing during `dbt test`). The prior-version SCD2 filter mirrors the bridge-coverage test (`test_asset_class_reclassification_bridge_coverage`) so detection and the test catchment use the same definition of "additive transition."
   ```jinja
   {% if is_incremental() and needs_model_build() %}
     {{ run_svm_stablecoin_detection(
         consumer_model='token_transfer_metrics',
         bridge_table_name='_sc_detected_contracts',
         log_header='TOKEN TRANSFER METRICS'
     ) }}
   {% endif %}
   ```
   **Bridge macro SQL shape (per Porter Stress Test 2 requirement):** `create_stablecoin_detection_bridge` emits `CREATE OR REPLACE TEMPORARY TABLE <name> AS SELECT column1::VARCHAR AS contract_address FROM VALUES (...)` fired via `run_query()`, NOT a bare SELECT. The session temp table is the SINGLE source of truth the pred filter and CTE filter both reference via SQL subquery (see point 2). Mirrors `nextgen_dbt/macros/incremental/create_detected_events_bridge.sql:32-50`.
2. **`incremental_predicates` references the bridge via SQL subquery** (locked at parse time as a static string; Snowflake evaluates it at MERGE time when the session temp table exists). New macro `build_stablecoin_contract_date_pred_filter` wraps Phase 1.0's `build_chain_date_range_pred_filter` with the bridge OR clause:
   ```sql
   ((date_expr OR chain_backfill_OR_clause) OR dbt_internal_dest.contract_address IN (SELECT contract_address FROM _sc_detected_contracts))
   ```
   When the base resolves to `1=1` (full-refresh / unbounded), the macro short-circuits and returns `1=1` verbatim (bridge OR is redundant). **Note:** no `lower()` on `dbt_internal_dest.contract_address` — Bronze layer guarantees lowercase; the bridge lowercases addresses on insert. Applying `lower()` defeats Snowflake's hash-join optimization for zero correctness benefit. The CTE filter in the model body follows the same rule, guarded by `{% if is_incremental() %}` so the bridge subquery only appears when the temp table has been created.
3. **Watermark registry — rows in `CORE.REGISTRY.metadata_recency`** with `dimension_name='stablecoin_contracts', consumer_model='token_transfer_metrics'` (sibling rows for `token_address_metrics` land with PR 1.2). Emitted by `int_metadata_recency.sql` per-chain (over EVM active chains from `evm_chains_config()`). **First-build handling (per Porter Stress Test 5):** `update_metadata_recency` post-hook silently no-ops if the registry table doesn't exist — uninitialized registry rows cause the bridge's watermark lookup to fall back to epoch `'1970-01-01'`, which detects ALL stablecoin contracts as "new" on every run (infinite-backfill loop). The operational prerequisite before the first incremental run is: `dbt run -s int_metadata_recency --target <env>` BEFORE enabling `enable_stablecoin_detection`. Documented here + in metrics CLAUDE.md (Phase 2.4) + in `agg_daily_token_transfer_metrics` schema.yml.
4. **Post-hook `update_metadata_recency`** advances the watermark after a successful run — same mechanism as EVM consumers, gated by `enable_var='enable_stablecoin_detection'` (the refactored macro signature from PR #3725). On full-refresh, the bridge is a no-op because the pred filter resolves to `1=1`. **Canonical invocation:** `update_metadata_recency('stablecoin_contracts', 'token_transfer_metrics', 'GOLD.PROTOCOLS_METADATA.protocol_contracts', processed_chains=[], enable_var='enable_stablecoin_detection')` — empty `processed_chains` because stablecoin-contract detection is dim-level not chain-level. The third positional arg (`dimension_fqn`) MUST be the fully-qualified Snowflake view path (`GOLD.PROTOCOLS_METADATA.protocol_contracts`, correcting a prior plan typo) — `{{ ref() }}` does not resolve inside the macro's `EXECUTE IMMEDIATE` block.
5. **Rebuild protection:** if `detected_count / total_stablecoin_count > 0.5`, skip detection (dim rebuild in progress). If `detected_count > 10000`, skip with a manual-intervention log line. Safeguards inherited from `run_svm_stablecoin_detection` / `fact_evm_token_transfers`.
6. **Orphan cleanup post-hook (per Bolton SA2).** Contracts reclassified AWAY from `stablecoin` (e.g. `stablecoin` → `wrapped_token`) are subtractive transitions — the cube's `WHERE token_asset_class='stablecoin'` cheat filter means staging never carries rows for the reclassified contract, so the standard `delete+insert` keyed on `unique_key IN staging` never reaches the orphaned historical rows. The `cleanup_orphan_stablecoin_contracts` post-hook macro at `nextgen_dbt/macros/snowflake/hooks/cleanup_orphan_stablecoin_contracts.sql` runs after `update_metadata_recency` on every Phase 1.x cube and DELETEs rows whose `(chain, contract_address)` SCD2 row resolves to `prev.asset_class = 'stablecoin' AND prev.is_current = FALSE AND prev.effective_end_ts <> '9999-12-31' AND prev.effective_end_ts > <synced_through_ts>` — the watermark-aware catchment that finds genuine subtractive transitions but leaves cosmetic re-stamps untouched. Mirrors `cleanup_orphan_token_transfers` from core/evm; gated by the same `enable_stablecoin_detection` var as the additive bridge. Companion test `test_asset_class_orphan_cleanup_coverage` asserts the cleanup ran (cube row counts post-DELETE align with the dim's current `stablecoin` universe). v1 semantic post-cleanup: the cube reflects the dim's `stablecoin` set on each run, not "as-of-last-full-refresh's classification." Both bridges share the same prior-version SCD2 LEFT JOIN shape (additive: `prev <> 'stablecoin' AND cur = 'stablecoin'`; subtractive: `prev = 'stablecoin' AND cur <> 'stablecoin'`), so detection and cleanup are symmetric across the SCD2 boundary.

**Files comprising the detection + cleanup stack:**
- `nextgen_dbt/macros/incremental/build_stablecoin_contract_date_pred_filter.sql` — wraps `build_chain_date_range_pred_filter` with the bridge OR clause. Supports Mode A (lookback) + Mode C (bounded range) + chains + bridge.
- `nextgen_dbt/models/metrics/cubes/agg_daily_token_transfer_metrics.sql` — execute-block before `{{ config() }}`, CTE filter widened with bridge OR (guarded by `is_incremental()`), pred filter swapped to bridge-aware variant, post-hook `update_metadata_recency` + `cleanup_orphan_stablecoin_contracts` added.
- `nextgen_dbt/models/registries/int_metadata_recency.sql` — per-chain `(stablecoin_contracts, token_transfer_metrics)` epoch rows for EVM active chains.
- `nextgen_dbt/macros/utils/log_run_configuration.sql` — `enable_stablecoin_detection` + `fully_backfill_contracts` log entries + docstring.
- `nextgen_dbt/macros/incremental/run_svm_stablecoin_detection.sql` — additive-detection macro; carries the prior-version SCD2 LEFT JOIN that filters cosmetic re-stamps from genuine additive transitions. Reused vm-agnostic from PR #3725 (SVM); rename to `run_stablecoin_detection` deferred to a hygiene PR.
- `nextgen_dbt/macros/snowflake/hooks/cleanup_orphan_stablecoin_contracts.sql` — post-hook macro mirroring `cleanup_orphan_token_transfers`; DELETEs cube rows whose contract is a subtractive transition (`prev.asset_class='stablecoin' AND cur.asset_class<>'stablecoin'`) within the watermark-aware catchment.
- `nextgen_dbt/tests/metrics/test_asset_class_reclassification_bridge_coverage.sql` — severity=error test for additive coverage: contracts newly-classified as stablecoin in prior 30 days have rows at every (chain, contract, block_date) where the labeled view shows stablecoin transfers.
- `nextgen_dbt/tests/metrics/test_asset_class_orphan_cleanup_coverage.sql` — severity=error sibling for subtractive cleanup: cube row counts post-DELETE align with the dim's current `stablecoin` universe (no orphan rows remain).
- Reused from PR #3725 (SVM): `create_stablecoin_detection_bridge`, `update_metadata_recency` (vm-agnostic despite naming).
- All six §1.x daily cubes wire both post-hooks (`update_metadata_recency` then `cleanup_orphan_stablecoin_contracts`); supply + fees cubes inherit the same shape; `agg_daily_token_address_metrics` is wired identically.

**Default var stance:** `enable_stablecoin_detection: false` (set by PR #3725 for SVM; unchanged by PR 1.4). Plan initially specified `true`; pinned to `false` because the var is shared with SVM consumer models — flipping it to `true` would change SVM behavior as a side effect of a mart PR. Operators flip to `true` per-run (`--vars`) after the §1.4 operator runbook completes (registry init + first incremental).

**COMPANION PR — `gokustats-back-end`:** `enable_stablecoin_detection: Optional[bool] = None` on `NextgenDbtConfig` + `vars_dict` passthrough. Same shape as EVM's `enable_event_detection`. Not shipped by PR #3725 (no Dagster wiring for the SVM side); lands alongside PR 1.4.

**Cost:** detection queries are <1s (Slydell Q5 measured PROTOCOL_CONTRACTS at 2 partitions / 83 KB). Full-refresh blast is the same as §1.1 full-refresh; bridge scoping applies to incremental only. Negligible overhead.

**Acceptance criterion:** simulate an additive reclassification (non-`stablecoin` → `stablecoin`) via a manual SCD2 update in dev; the next incremental `dbt run` on the mart should backfill that contract's historical block_dates. Simulate a subtractive reclassification (`stablecoin` → not-`stablecoin`); the next run should DELETE the orphan rows via the cleanup post-hook. Second run sees watermark advanced, no re-trigger. Verified via row-count delta + watermark-delta test + both `test_asset_class_reclassification_bridge_coverage` (additive coverage) and `test_asset_class_orphan_cleanup_coverage` (subtractive cleanup) passing.

**Second bridge pattern (Phase 3+) — cheat-filter-removal bridge:**

When the v1 `WHERE token_asset_class = 'stablecoin'` cheat filter is dropped to expand the mart's asset-class coverage, contracts previously out-of-scope (e.g. every governance_token contract with historical token_transfers) become in-scope retroactively. A dedicated bridge macro handles this:

- **Macro name:** `nextgen_dbt/macros/incremental/create_cheat_filter_removal_bridge.sql`. Same shape as `create_detected_stablecoin_bridge` — session temp table populated in an execute block, subquery reference in `incremental_predicates`.
- **Trigger:** the PR that drops the cheat filter from a given cube's SQL. In the same PR, the execute-block detection scans `gold_protocol_contracts` for contracts where `asset_class IN (<newly in-scope list>) AND is_current = TRUE` and writes them to the bridge.
- **Pred filter:** extends the DELETE to reach historical dates for the newly-in-scope contracts (same mechanism as the stablecoin detection bridge, just keyed on asset_class expansion instead of incremental reclassification).
- **Production event:** dropping the cheat filter is gated by Chris sign-off + `allow_full_refresh_<cube>_metrics=true` full-refresh on every affected cube in the agnostic family. Not a routine operation — treated like a chain onboarding.
- See §"Expansion path — dropping the cheat filter" after Phase 1 exit criteria for the full rollout sequence.

Phase 1 does NOT implement this macro. Phase 1 ships the cheat filter and the retroactive-detection bridge (above); the removal-bridge macro is a follow-up lined up for Phase 3+.

### 1.5 `dim_metric_catalog`

**Owner:** Bolton (semantic layer, definition authorship) + **Peter** (dbt scaffolding).

**Files created:**
- `nextgen_dbt/models/metrics/dim_metric_catalog.sql` — the catalog table.
- `nextgen_dbt/models/metrics/metric_catalog_seed.csv` (or yml) — seed data.
- `nextgen_dbt/models/metrics/schema.yml` entry.
- Huntress tag: `analyst_entry_point` on every row (Joanna §6).

**Schema:**
```sql
metric_name          VARCHAR(80)    NOT NULL UNIQUE
definition           VARCHAR(4000)  -- 1–3 sentence business definition
canonical_view       VARCHAR(200)   -- fully-qualified view or table
canonical_filter     VARCHAR(4000)  -- WHERE clause to compute this metric
canonical_group_by   VARCHAR(2000)  -- grain expressible from canonical_view
owning_cube          VARCHAR(200)   -- which cube materializes this, if any
shape                VARCHAR(40)    -- 'scalar_time_series' / 'multi_dimensional' / 'derived_ratio'
parity_status        VARCHAR(40)    -- 'parity_verified' / 'parity_drift_known' / 'parity_warn' / 'nextgen_only'
legacy_source        VARCHAR(400)   -- path to legacy macro/model if migrated
has_freshness_columns BOOLEAN       -- TRUE when the owning_cube exposes the §1.6 freshness contract
last_changed_at      TIMESTAMP_NTZ
tags                 ARRAY
```

**schema.yml `data_type:` per column (contract-enforced):** `varchar` for `metric_name`, `definition`, `canonical_view`, `canonical_filter`, `canonical_group_by`, `owning_cube`, `shape`, `parity_status`, `legacy_source`; `boolean` for `has_freshness_columns`; `timestamp_ntz` for `last_changed_at`; `array` for `tags`.

**Materialization:** `table`, daily refresh, MEDIUM warehouse (trivial). Seed-driven in v1; future: generated from `semantic_models:` yml. Config includes `contract={"enforced": true}` to match Phase 1 exit criterion.

**Tests:** `unique`+`not_null` on `metric_name`; `relationships` (warn-only) from `owning_cube` → existing cube tables.

**Minimum seed set for Phase 1 close (per Bolton §1a, 18 legacy metrics):**
`stablecoin_transfer_volume`, `stablecoin_daily_txns`, `stablecoin_avg_txn_value`, `stablecoin_dau`, `artemis_*` variants (4), `p2p_*` variants (4), `stablecoin_supply` (pointed at §2.2, marked `pending_phase_2`), `p2p_stablecoin_supply` (pending phase 2), `stablecoin_fees`/`avg`/`median`/`_native` (pending phase 2), plus nextgen-only: `release_volume_usd`, `deposit_volume_usd`.

**Artemis `canonical_view` policy (per Bolton SB2 resolution, ratified 2026-04-23):** the four `artemis_*` metrics (`artemis_stablecoin_transfer_volume`, `artemis_stablecoin_daily_txns`, `artemis_stablecoin_avg_txn_value`, `artemis_stablecoin_dau`) have `canonical_view = GOLD.EVM.VW_TOKEN_TRANSFERS_LABELED` — NOT `CORE.METRICS.DAILY_TOKEN_TRANSFER_METRICS`. Reason: the artemis filter per §A1 references `from_category_id`, `to_category_id`, `from_sub_category_id`, `to_sub_category_id`, `from_application_id` — all five were dropped from the cube grain per the §1.1 grain collapse (10 → 5 dims). The cube physically cannot serve artemis-flavored reads; consumers compute them against the labeled view directly. `canonical_filter` on each artemis row carries the full §A1 expression: `token_asset_class='stablecoin' AND from_category_id != 'mev' AND to_category_id != 'mev' AND NOT (from_sub_category_id IN ('cex','market_maker') AND to_sub_category_id IN ('cex','market_maker') AND from_application_id = to_application_id)`. This pays the labeled-view scan cost on each consumer query — acceptable in v1 given the agnostic-family cube is explicitly the consumer surface for "entity-grain-independent" reads and the labeled view is the consumer surface for "entity-grain-dependent" reads. Documented in metrics CLAUDE.md §2.4 as one of the two read paths.

**Artemis parity test (per Bolton SB2, cross-reference §1.7):** the nextgen-side SQL for `compare_{chain}_stablecoin_volume.sql WHERE branch='artemis'` queries `vw_evm_token_transfers_labeled` with the full §A1 filter, NOT `agg_daily_token_transfer_metrics`. The parity-test macro `compare_stablecoin_volume_for_branch(chain, branch)` (§1.7) must dispatch on branch: `all`/`p2p` → cube, `artemis` → labeled view.

**Cost:** <$5/yr.

**Acceptance criterion:** every row on Slack's last 60d of metric-related questions resolves to exactly one `metric_name` in the catalog (Joanna spot-check). Huntress search for "stablecoin transfer volume" returns the row with the canonical view path.

### 1.6 Freshness columns on every mart

**Owner:** Peter. Rolled into PRs 1.1 + 1.2 + 1.3 (not a separate PR unless stragglers appear).

**Scope — cube tables only.** This freshness contract applies to ALL Phase 1 / 1.9 / 1.10 / Phase 2 CUBE tables (materialized=incremental with transformation state). It explicitly EXCLUDES:
- `dim_metric_catalog` (discoverability lookup, materialized=table, no per-row transformation state — `last_changed_at` is the only signal-bearing temporal column; `computed_at` / `last_loaded_at` / `is_backfill_in_progress` would be redundant or always-false noise).
- Future seed-backed static tables in the metrics family that follow the same shape.

Per Chris 2026-04-23 post-PR-#3922-merge: transformation-state columns belong on transformed artifacts, not on discoverability lookups.

Every mart CUBE model adds four columns, populated via the model SELECT clause (NOT via Snowflake column `DEFAULT <expr>` — dbt MERGE always provides all columns from staging, so `DEFAULT` never fires):
- `computed_at TIMESTAMP_NTZ` — populated as `current_timestamp::timestamp_ntz as computed_at` in the model SELECT. When this row was written/updated.
- `data_through_date DATE` — populated as `block_date as data_through_date` (at daily grain this equals the grain's `block_date`; diverges during multi-day backfill). The max block_date whose data is reflected in this row.
- `last_loaded_at TIMESTAMP_NTZ` — populated as `current_timestamp::timestamp_ntz as last_loaded_at` in the SELECT. Last mart run timestamp captured at write time.
- `is_backfill_in_progress BOOLEAN` — populated via parse-time Jinja in the SELECT:
  ```sql
  {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
  ```
  Single-pass; captures whether this specific invocation is a full-refresh. No post-hook UPDATE needed. After an FR completes, the next incremental run overwrites these rows with FALSE in the normal lookback window; rows outside the lookback remain TRUE until re-touched — acceptable operational signal.

**Documentation:** column docs on every cube's schema.yml reference a shared doc block `freshness_columns` in `nextgen_dbt/models/metrics/__freshness.md`.

**Rollup-cube `data_through_date` semantic (per Bolton SA7 resolution):** for weekly/monthly rollup cubes (§1.9), `data_through_date = MAX(block_date)` computed from the daily sibling cube within the same rollup partition — NOT the rollup's `week_start_date` or `week_start_date + 6`. Reason: a current-week row's data reflects the latest-ingested daily data, which may precede the week's Sunday. Consumers checking freshness on rollup cubes use the SAME threshold semantics as on daily cubes (`WHERE data_through_date >= CURRENT_DATE - 1`). Entity cube (§1.10) follows the daily-cube convention since its grain is daily (`data_through_date = block_date`).

**Historical-NULL policy for added columns (per Porter Stress Test 6 resolution):** when a new column is added to a cube via `on_schema_change="append_new_columns"`, historical rows (beyond the 7-day lookback window) receive NULL for the new column until the next full-refresh. Policy:
- **Freshness columns (`computed_at`, `last_loaded_at`, `data_through_date`, `is_backfill_in_progress`):** historical NULL is EXPECTED (these track when the row was written; old rows predate the addition). No backfill required.
- **Metric columns (e.g. a future `gov_transfer_count`):** historical NULL is AMBIGUOUS — `AVG()` excludes NULL rows, `SUM()` treats NULL as zero but `COUNT(metric)` excludes NULL. Policy: treat added metric columns as "NULL = not-yet-computed"; document the column's `first_populated_after` date in its schema.yml description; consumers explicit-filter `WHERE gov_transfer_count IS NOT NULL` when the semantic is "actually computed rows." Alternative: a backfill PR that populates historical rows — use `allow_full_refresh_<cube>=true` + a coordinated rerun, gated by Chris sign-off.
- **Column RENAME is NOT supported** by `on_schema_change="append_new_columns"` — rename creates a new column (NULL historical) and orphans the old column (stale historical data, no new updates). Column renames require a full-refresh PR gated by `allow_full_refresh_<cube>=true` + Chris sign-off.

**Test:** `dbt_utils.expression_is_true: data_through_date <= CURRENT_DATE()` on every mart.

**Consumer impact:** analysts can `WHERE data_through_date >= CURRENT_DATE - 1` to guarantee 24h freshness without a dbt source freshness alert.

**Acceptance criterion:** all Phase 1 CUBE TABLES (7 daily cubes + 12 rollup cubes + 1 entity cube = 20 cube tables; `dim_metric_catalog` is explicitly excluded per §Scope above) expose the four freshness columns; contract-enforced via schema.yml.

**Watermark-advance contract for rollup cubes (closes #3996):** sibling rows in `CORE.REGISTRY.metadata_recency` exist for every cube (daily, weekly, monthly, entity) for run-health observability. The `update_metadata_recency` post-hook macro accepts a `cadence` argument (`'daily'` | `'weekly'` | `'monthly'`) which controls how `synced_through_ts` advances:

- **Daily cubes** (`cadence='daily'`, the macro default): `synced_through_ts` advances to `MAX(effective_start_ts)` of the dimension. Daily cubes consume the latest dim state every run; the watermark reflects "ratified through the latest dim entry."
- **Weekly cubes** (`cadence='weekly'`): `synced_through_ts` advances to `LEAST(MAX(effective_start_ts), DATE_TRUNC('WEEK', CURRENT_DATE)::TIMESTAMP_NTZ)`. The clamp caps the watermark at the START of the current week — i.e., the cube's contract is "I have ratified all dim changes effective at or before the most recent completed cadence boundary." A daily-style advance would over-claim ratification of the in-flight week.
- **Monthly cubes** (`cadence='monthly'`): same semantic clamped to `DATE_TRUNC('MONTH', CURRENT_DATE)`.

Rollup cubes do not run the §1.4 detection bridge — the watermark is purely an observability anchor. The cadence-aware advance keeps that anchor truthful: a downstream sanity check that compares the rollup's watermark against a cadence-bounded target cannot be misled by a watermark that races ahead of completed cadence work. Day-1 enable inherits the same invariant — the first run of a freshly-enabled rollup cube ratifies through the most recent completed cadence boundary, not whatever `MAX(effective_start_ts)` happens to be at run time. New cadences require both a macro update and an entry in this table.

### 1.7 Parity test expansion (26 chains × 3 branches)

**Status:** parity-test framework implemented in PR 1.7 (#3974). 17 of 26 chains enabled (16 migrated from `tests/core/evm/` + tron); 9 ship `enabled=false` with `pending_nextgen_mart` tag awaiting nextgen-mart siblings. Universe-drift diagnostic + Slack triage playbook in `nextgen_dbt/documentation/operations/parity_failures_slack_triage.md`. Dagster weekly-asset wiring (spec step 5) is a follow-up `gokustats-back-end` PR.

**Owner:** Bolton (semantic / definition parity) + **Peter** (macro + dbt scaffold).

**Current state:** 16 chains × 1 branch at `nextgen_dbt/tests/core/evm/compare_{chain}_stablecoin_volume.sql` (arbitrum, avalanche, base, bsc, celo, ethereum, hyperevm, kaia, linea, monad, optimism, plasma, polygon, sei, sonic, tempo — Porter B2). Hard-coded contract lists inline.

**Target state per Bolton §5a:**
1. **All 26 chains.** Add 10 test files to cover the delta: aptos, katana, mantle, near, ripple, solana, stellar, sui, ton, tron. Template from `compare_polygon_stablecoin_volume.sql`. Solana + non-EVM chains use the SVM-sibling path where a nextgen equivalent exists; skip with `enabled=false` where no nextgen mart target exists yet (flag as follow-up). The 16 existing chain tests are migrated from `tests/core/evm/` → `tests/metrics/` (not duplicated) in the same PR.
2. **Parameterize contract list.** NEW macro `nextgen_dbt/macros/metrics/get_stablecoin_contracts.sql`:
   ```sql
   {% macro get_stablecoin_contracts(chain_name) %}
     SELECT contract_address FROM {{ ref('gold_protocol_contracts') }}
     WHERE chain = '{{ chain_name }}' AND asset_class = 'stablecoin' AND is_current = true
   {% endmacro %}
   ```
   Every parity test replaces its hard-coded contract list with this macro call.
3. **Per-branch × 3 (all / artemis / p2p).** NEW macro `compare_stablecoin_volume_for_branch(chain, branch)` templates the compare logic; each chain file instantiates three calls.
4. **Full metric surface.** Extend compare from `SUM(amount_usd)` + `COUNT(*)` to: `transfer_volume_usd`, `transfer_count`, `unique_senders`, `mint_volume_usd`, `burn_volume_usd`. Tolerance:
   - **Volumes (`all`/`p2p` branches):** 0.1% relative.
   - **Counts from same block source (`transfer_count`, `unique_transactions`):** 0 absolute.
   - **Derived distinct-counts (`unique_senders`, `unique_receivers`):** `MAX(0.01% relative, 1 absolute)` — allows a ±1 floor for day-boundary dedup-timing differences across independent pipelines (Peter/Bolton I4).
   - **`artemis` branch tolerance: 30% relative** (loose safety net, directional-surprise signal only — see §A1 ratification 2026-04-23). Nextgen is EXPECTED to exceed legacy by the volume of non-max transfers per multi-transfer tx; tolerance only flags the alarming direction (nextgen < legacy) or outlier magnitudes.
   - **Tests ship with explicit `snowflake_warehouse='NEXTGEN_EVM_MEDIUM'`** in the test config block — do NOT inherit `NEXTGEN_EVM_XL` from the existing tests-in-core/evm. Both sides (mart + legacy staging) are pre-materialized tables; MEDIUM is sufficient (Slydell IMPORTANT 1).
5. **Weekly Dagster run.** NEW asset in `gokustats-back-end/artemis_dagster/assets/dbt_parity.py` (Porter B3): schedule `@weekly`, flips `run_legacy_comparison=true`, posts warn-set summary to `#data-platform` via the standard Slack formatter. Message template: one row per failed comparison — `chain | branch | metric | diff% | snowflake_query_link | severity`. Default triage owner: data-on-call (rotation TBD post-v1). Escalation: diff persists 4+ weeks → blocks §1.7 cutover-gate sign-off.
   **Dagster ordering (per Porter Stress Test 7):** the parity asset declares `ins` (Dagster asset dependencies) pointing to each of the Phase 1 cube assets it reads (main + address + 5 grain-gap + 12 rollup + entity cube). This forces Dagster to schedule parity AFTER the main daily dbt build completes, preventing read-skew where parity reads a mid-refresh cube against a fully-refreshed legacy source. Without this ordering, parity tests would produce spurious failures or miss regressions depending on the mid-build state.
6. **Universe-drift diagnostic test (per Bolton SA4, additive to the parity suite).** NEW test file `nextgen_dbt/tests/metrics/stablecoin_universe_drift.sql`: for each chain, compare the nextgen stablecoin contract set (from `gold_protocol_contracts WHERE asset_class='stablecoin' AND is_current=TRUE`) against the legacy staging set (contracts referenced in `fact_<chain>_stablecoin_metrics_all`). Report `(chain, set_origin, contract_address)` for contracts in only one of the two sets. Severity `warn`. Expected state: small symmetric differences (dim lags legacy by a week when a stablecoin deprecates; dim leads legacy by a week when a new one lists). Large asymmetric drift signals a universe-alignment problem that numeric-tolerance parity tests would silently attribute to numeric drift. Gates the §1.7 cutover — universe-drift must be bounded before legacy decommission.
7. **Severity `warn` during dual-run; flip to `error` at legacy decommission** (post-v1, separate PR).

**Cost:** 26 chains × 3 branches × 5 metrics = 390 diff queries. Each query reads mart + legacy staging tables (both pre-materialized) → ~1-3s on MEDIUM. Weekly run: 390 × 2s = ~13 min on MEDIUM = ~0.87 credits/week = **~$90/year if run weekly** (Slydell Q6 empirical). The initial plan's $460 estimate assumed enriched-view reads at 5s/query; that's not the design.

**Files:**
- `nextgen_dbt/tests/metrics/compare_{chain}_stablecoin_volume.sql` — 26 files (16 migrated from `tests/core/evm/` + 10 new).
- `nextgen_dbt/macros/tests/compare_stablecoin_volume_for_branch.sql` — lives in `macros/tests/` alongside other test-template macros (Porter I2).
- `nextgen_dbt/macros/metrics/get_stablecoin_contracts.sql`
- `gokustats-back-end/artemis_dagster/assets/dbt_parity.py`

**Cutover-gate test (one-shot, not in CI):** row-by-row full-refresh compare per chain per branch per metric. Results stored as dbt snapshot in `nextgen_dbt/snapshots/metrics_cutover_audit.sql`. Sign-off threshold per Bolton §5c: ≥99.9% row match on volumes, 100% on counts. Chris countersigns before legacy decommission is scheduled.

**Acceptance criterion:** 26 × 3 = 78 parity tests at `severity='warn'`, green on the 10 chains already covered + at least 10 of the 16 newly-added chains (some non-EVM may stay yellow pending svm-sibling mart). Weekly Dagster run produces a Slack summary.

**Source path for the legacy-comparison side.** Per the C-vs-B bifurcation in §1.11, the parity-test legacy-side query reads OLD-gold-priced data. PR 1 of the §1.11 rollout ships parity sibling cubes that mirror this shape natively under `parity_agg_daily_token_*`; PR 2 of that rollout switches the parity-test source from inline legacy-shape recomputation to the parity cubes directly. Until PR 2 lands, parity tests recompute B-priced legacy comparison values inline; after PR 2, they read from `parity_agg_daily_token_*` for stable shape + lower per-test query cost.

**Metric-pair index** (Phase 0 #2, PR #4089): the canonical legacy ↔ nextgen extraction pairs for the parity gate ship at `nextgen_dbt/contracts/metrics_parity_index.yml`, with a human-facing companion at `nextgen_dbt/documentation/contracts/metrics_parity_index.md`. The YAML carries one entry per canonical v1 stablecoin metric — legacy table + extraction query + macro reference, nextgen cube + extraction query + model reference, per-metric tolerance, `owner_on_failure` routing, and `parity_status` classification (`parity_warn` / `parity_drift_known` / `pending_phase_2` / `nextgen_only`). Used by the `dbt_parity` Dagster asset (gokustats `Phase 0 #4`, PR #5478) for the daily YAML-driven gate, and by the future `parity-check` Claude skill for hand-run side-by-sides. Adding a metric to the parity surface = a new entry in the index + a tolerance choice; no code changes elsewhere. Placeholder convention (`<DATE_RANGE_START>`, `<DATE_RANGE_END>`, `<CONTRACT_LIST>`) and `parity_status` consumer behavior are spelled out in the companion README.

### 1.8 Address-label view chaining fix

**Owner:** Samir (pipeline). **Peter reviews** for dbt-layer impact.

Per ratified Q7 ("stablecoin first is right. I think it will require address labels. that is a quick fix due to view chaining though"):

**Problem:** Phase 1.1–1.3 need `vw_evm_token_transfers_labeled` to resolve address labels consistently for `unique_senders` correctness. Today the view chain may short-circuit or miss some label sources. Chris flagged this as "quick" — a view-definition edit, not a pipeline rebuild.

**Scope:** audit `nextgen_dbt/models/core/evm/vw_evm_token_transfers_labeled.sql` LEFT JOIN chain against `dim_all_addresses_labeled_gold` and `eoa_addresses`. Confirm labels resolve for (a) EOAs with labels, (b) EOAs without labels, (c) contracts with `protocol_contracts` hits, (d) contracts without. Add a test `nextgen_dbt/tests/core/evm/test_labeled_view_coverage.sql` that counts unlabeled rows by class and alerts if any class drops.

**Cost:** trivial (view edit, no materialization change).

**Acceptance criterion:** Samir's audit confirms all four label-resolution paths return the expected label column; test passes against `--target prod` lookback.

### 1.9 Weekly + monthly rollup cubes (ratified 2026-04-23 per Review-pass §A2; DIRECT read path per §A5 revision 2026-04-23 11:17 UTC)

**Status:** 12 of 13 rollup cubes implemented in PR 1.9 (#3983), shipped `enabled=false` per standing-job-assignment discipline; companion `gokustats-back-end` PR #5450 wired the 12 `allow_full_refresh_*_token_metrics_*` vars. Phase 1.10 entity rollup cube outstanding (now SHIPPED — see §1.10).

**Owner:** Peter (dbt). **Bolton reviews** rollup-SQL discipline per cube (additive SUM from daily sibling; distinct-count fresh on labeled view at rollup grain).

Twelve rollup cubes total — weekly + monthly siblings for each daily grain-gap cube except the address-grain cube (which does not roll cleanly at address × week/month without a per-sender-per-week fresh scan that defeats the purpose).

**Source path per A5 ratification:** each rollup cube reads the labeled view DIRECTLY for distinct-count recompute; additive metrics continue to SUM from the daily sibling cube (cheap, avoids re-scanning the labeled view for columns that roll trivially). Derivation from the address mart is deferred to the follow-up optimization lane at [#3916](https://github.com/Artemis-xyz/dbt/issues/3916) — Chris accepts the higher starting cost (~$260/yr per rollup cube) for the cleaner single-hop mental model + single-hop detection semantics.

**Files created (12 sibling files under `nextgen_dbt/models/metrics/cubes/`):**

Weekly:
- `agg_weekly_token_transfer_metrics.sql` at `(week_start_date, artemis_chain_id, contract_address, token_symbol, labeled_transfer_type)` — sibling of §1.1.
- `agg_weekly_token_metrics_chain_token.sql` at `(week_start_date, artemis_chain_id, contract_address)`.
- `agg_weekly_token_metrics_chain.sql` at `(week_start_date, artemis_chain_id)`.
- `agg_weekly_token_metrics_chain_transfer_type.sql` at `(week_start_date, artemis_chain_id, labeled_transfer_type)`.
- `agg_weekly_token_metrics_symbol_transfer_type.sql` at `(week_start_date, contract_address, token_symbol, labeled_transfer_type)`.
- `agg_weekly_token_metrics_symbol.sql` at `(week_start_date, contract_address, token_symbol)`.

Monthly: same set, `agg_monthly_*`, with `(month_start_date, ...)` grain.

**Time dimension:**
- `week_start_date DATE` = `DATE_TRUNC('week', block_date)` (ISO week, Monday-start — matches Snowflake default when `WEEK_START=1`).
- `month_start_date DATE` = `DATE_TRUNC('month', block_date)`.

**Rollup SQL discipline (Bolton, baked into each cube; non-additive enumeration per Porter Stress Test 9):**

| Metric family | Additive? | Rollup operation | Source |
|---|---|---|---|
| `transfer_volume_usd/native`, `transfer_count`, `unique_transactions`, `mint/burn/release/deposit_volume_usd/native` | YES — additive | `SUM(<col>)` over daily rows in the period | **Daily sibling cube** — cheap |
| `unique_senders`, `unique_receivers` | NO — distinct-count | `COUNT(DISTINCT from_address/to_address)` **recomputed fresh** over the rollup period | `vw_evm_token_transfers_labeled WHERE token_asset_class='stablecoin'` + grain filters — LARGE warehouse (EOA double-join cost) |
| `avg_txn_value` (and any `avg_*` ratio metric) | NO — ratio-of-sums | Recompute fresh as `SUM(transfer_volume_usd) / NULLIF(SUM(transfer_count), 0)` at the rollup grain, NOT `AVG(daily_avg_txn_value)` — averaging averages doesn't weight by count | Daily sibling cube additive columns (cheap — both numerator and denominator already additive) |
| `median_*`, `percentile_*` | NO — order-statistic | Recompute fresh via `PERCENTILE_CONT`/`APPROX_PERCENTILE` against labeled view at rollup grain | `vw_evm_token_transfers_labeled` — LARGE |
| `stddev_*`, `variance_*` | NO — second-moment | Recompute fresh via `STDDEV`/`VAR_POP` against labeled view at rollup grain | `vw_evm_token_transfers_labeled` — LARGE |

**NEVER sum distinct-count / ratio / order-statistic / second-moment columns across time.** Only strictly-additive columns (sums, counts) compose via SUM across the rollup period. Every other metric family requires fresh recompute at the rollup grain. If the fresh-recompute family is too expensive to ship at v1 scale, scope the cube's metric surface to additives-only and defer the non-additive expansion to Phase 2+. v1 §1.9 rollup cubes ship the additive surface + `unique_senders`/`unique_receivers` only; `avg_txn_value` and order-statistics are out of v1 rollup scope.

**Config block — weekly sibling (template, all 6 weekly cubes follow):**

```python
{{ config(
    alias="weekly_token_transfer_metrics",  -- swap per cube
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(49, 'week_start_date')],  -- 7-week lookback (49 days)
    cluster_by=["week_start_date", "artemis_chain_id"],  -- second key varies with cube grain
    snowflake_warehouse=warehouse_size,
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],  -- LARGE required — every rollup cube recomputes fresh distinct-counts on the labeled view at rollup-grain window per §A5
    full_refresh=var("allow_full_refresh_weekly_token_transfer_metrics", false),
    on_schema_change="append_new_columns",
    database="CORE", schema="METRICS", group="metrics",
    tags=["metrics", "stablecoin", "weekly", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}
```

**Config block — monthly sibling:** same shape with `month_start_date`, `incremental_predicates=[build_date_pred_filter(92, 'month_start_date')]` (3-month lookback ≈ 92 days), `allow_full_refresh_monthly_*` var. Same warehouse discipline.

**CTE template — weekly rollup cube SQL body (per Bolton SA8, explicit to prevent a Phase 1.9 PR from routing through a single-source query that silently sums distinct-counts):**

```sql
-- depends_on: {{ ref('agg_daily_token_transfer_metrics') }}
-- depends_on: {{ ref('vw_evm_token_transfers_labeled') }}

WITH additive AS (
    SELECT
        DATE_TRUNC('week', block_date)      AS week_start_date,
        artemis_chain_id,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,
        SUM(transfer_volume_usd)    AS transfer_volume_usd,
        SUM(transfer_volume_native) AS transfer_volume_native,
        SUM(transfer_count)         AS transfer_count,
        SUM(unique_transactions)    AS unique_transactions,
        SUM(mint_volume_usd)        AS mint_volume_usd,
        SUM(mint_volume_native)     AS mint_volume_native,
        SUM(burn_volume_usd)        AS burn_volume_usd,
        SUM(burn_volume_native)     AS burn_volume_native,
        SUM(release_volume_usd)     AS release_volume_usd,
        SUM(release_volume_native)  AS release_volume_native,
        SUM(deposit_volume_usd)     AS deposit_volume_usd,
        SUM(deposit_volume_native)  AS deposit_volume_native
    FROM {{ ref('agg_daily_token_transfer_metrics') }}
    WHERE {{ build_date_cte_filter('block_date', 49) }}
    GROUP BY 1, 2, 3, 4, 5, 6
),
fresh_dau AS (
    -- DIRECT from labeled view per §A5 ratified 2026-04-23 11:17 UTC
    SELECT
        DATE_TRUNC('week', tt.block_date)   AS week_start_date,
        tt.artemis_chain_id,
        tt.contract_address,
        tt.token_symbol,
        tt.token_asset_class,
        tt.labeled_transfer_type,
        COUNT(DISTINCT tt.from_address)     AS unique_senders,
        COUNT(DISTINCT tt.to_address)       AS unique_receivers
    FROM {{ ref('vw_evm_token_transfers_labeled') }} tt
    WHERE tt.token_asset_class = 'stablecoin'
      AND tt.block_date >= DATE_TRUNC('week', DATEADD(day, -49, SYSDATE()::date))
    GROUP BY 1, 2, 3, 4, 5, 6
)
SELECT
    a.*,
    f.unique_senders,
    f.unique_receivers,
    -- metric_hash, value_hash, freshness columns per §1.1 convention with week_start_date substituted for block_date
    md5(concat_ws('|',
        coalesce(to_char(a.week_start_date, 'YYYY-MM-DD'), ''),
        coalesce(a.artemis_chain_id, ''),
        coalesce(lower(a.contract_address), ''),
        coalesce(a.token_asset_class, ''),
        coalesce(a.labeled_transfer_type, '')
    )) AS metric_hash,
    md5(concat_ws('|', coalesce(a.transfer_volume_usd::varchar, '0'), ...)) AS value_hash,
    current_timestamp::timestamp_ntz AS computed_at,
    (SELECT MAX(block_date) FROM {{ ref('agg_daily_token_transfer_metrics') }}
     WHERE DATE_TRUNC('week', block_date) = a.week_start_date
       AND artemis_chain_id = a.artemis_chain_id) AS data_through_date,
    current_timestamp::timestamp_ntz AS last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} AS is_backfill_in_progress
FROM additive a
LEFT JOIN fresh_dau f USING (week_start_date, artemis_chain_id, contract_address, token_symbol, token_asset_class, labeled_transfer_type)
```

**Monthly cube CTE template:** identical shape with `DATE_TRUNC('month', block_date)` + 92-day window. Grain-gap rollup siblings (`_chain_token`, `_chain`, etc.) drop the grain columns that aren't part of the sibling's grain + change the FROM ref to the matching daily grain-gap cube. All 12 rollup cubes follow this dual-CTE pattern; single-source queries (reading only one of the two sources for all metrics) are a compile-ambiguity that Phase 1.9 PRs must avoid.

**Warehouse policy per rollup cube:**

| Rollup cube | Incremental | Full-refresh | Rationale |
|---|---|---|---|
| `agg_{weekly,monthly}_token_transfer_metrics` (main) | LARGE | 4XL | distinct-count recompute |
| `agg_{weekly,monthly}_token_metrics_chain_token` | LARGE | 4XL | distinct-count recompute |
| `agg_{weekly,monthly}_token_metrics_chain` | LARGE | 4XL | distinct-count recompute |
| `agg_{weekly,monthly}_token_metrics_chain_transfer_type` | LARGE | 4XL | distinct-count recompute |
| `agg_{weekly,monthly}_token_metrics_symbol_transfer_type` | LARGE | 4XL | distinct-count recompute |
| `agg_{weekly,monthly}_token_metrics_symbol` | LARGE | 4XL | distinct-count recompute |

All 12 rollup cubes pay the EOA double-join cost for fresh DAU. Cubes that ship ONLY additive metrics (and omit distinct-counts entirely) can downgrade to MEDIUM — that's an optimization follow-up, not a v1 choice.

**Hash + freshness:** same convention as §1.1 (concat_ws with coalesce, freshness populated via SELECT). Grain column inside the hash is `to_char(week_start_date, 'YYYY-MM-DD')` / `to_char(month_start_date, 'YYYY-MM-DD')`.

**COMPANION PRs — `gokustats-back-end`:** twelve new vars (`allow_full_refresh_{weekly,monthly}_token_transfer_metrics` + `allow_full_refresh_{weekly,monthly}_token_metrics_{chain_token,chain,chain_transfer_type,symbol_transfer_type,symbol}`) require `NextgenDbtConfig` + `vars_dict` passthrough wiring. Land as one companion PR covering all twelve.

**Tests per rollup cube:**
- `unique` + `not_null` on `metric_hash` + grain columns.
- `dbt_utils.unique_combination_of_columns` on grain.
- `dbt_utils.expression_is_true`: volumes ≥ 0.
- **Rollup-discipline SHADOW-parity invariant** (redesigned per Bolton SB1, replacing the original `SUM(daily) >= rollup` inequality which passes for both correct and sum-from-daily broken implementations): compute a SHADOW fresh `COUNT(DISTINCT from_address)` / `COUNT(DISTINCT to_address)` at the SAME rollup grain via a test-time query against `vw_evm_token_transfers_labeled`, and assert `rollup.unique_senders` EQUALS the shadow within tolerance = 0 (absolute) across every row in the rollup partition. Test file: `nextgen_dbt/tests/metrics/rollup_shadow_parity_{cube}.sql` per rollup cube. Test SQL shape:
  ```sql
  WITH shadow AS (
      SELECT DATE_TRUNC('week', block_date) AS week_start_date,
             artemis_chain_id, contract_address, token_symbol, token_asset_class, labeled_transfer_type,
             COUNT(DISTINCT from_address) AS shadow_unique_senders,
             COUNT(DISTINCT to_address)   AS shadow_unique_receivers
      FROM {{ ref('vw_evm_token_transfers_labeled') }}
      WHERE token_asset_class = 'stablecoin'
        AND block_date >= DATE_TRUNC('week', DATEADD(day, -49, SYSDATE()::date))
      GROUP BY 1, 2, 3, 4, 5, 6
  )
  SELECT c.week_start_date, c.artemis_chain_id, c.contract_address, c.labeled_transfer_type,
         c.unique_senders, s.shadow_unique_senders,
         c.unique_receivers, s.shadow_unique_receivers
  FROM {{ this }} c
  LEFT JOIN shadow s USING (week_start_date, artemis_chain_id, contract_address, token_symbol, token_asset_class, labeled_transfer_type)
  WHERE ABS(c.unique_senders - s.shadow_unique_senders) > GREATEST(0.01 * s.shadow_unique_senders, 1)
     OR ABS(c.unique_receivers - s.shadow_unique_receivers) > GREATEST(0.01 * s.shadow_unique_receivers, 1)
  ```
  Test fails loud when the cube's `unique_senders` value differs from the fresh shadow compute at the rollup grain. Detects sum-from-daily (where cube = `SUM(daily_unique_senders)` > shadow). Detects upstream label-resolution drift. Tolerance `MAX(1%, 1 absolute)` per Bolton I4 for day-boundary dedup-timing noise across independent pipelines. Severity `error` — this is the load-bearing invariant that the original `SUM(daily) >= rollup` test failed to provide (per Bolton SB1, the inequality passes for both correct and broken implementations; only a fresh-parity check distinguishes them).
- Freshness: `data_through_date <= CURRENT_DATE()`.

**Acceptance criterion:** 12 rollup cubes live; each week/month row's `unique_senders` equals a fresh `COUNT(DISTINCT from_address)` at that grain within count tolerance; invariant test green; steady-state runtime ≤60s per cube on LARGE.

### 1.10 Entity-grain rollup cube (ratified 2026-04-23 per Review-pass §A3)

**Status:** entity-grain cube implemented in PR 1.10 (#3999), shipped `enabled=false` per standing-job-assignment discipline. Companion `gokustats-back-end` PR #5453 wired `allow_full_refresh_token_metrics_by_entity`. Closes Joanna B1 / §A3.

**Owner:** Peter (dbt). **Bolton reviews** entity-grain semantics + doc blocks for the denormalized protocol columns. **Joanna consulted** — this cube is the source for the §2.5 `EZ_*_METRICS` generator.

A daily rollup from the contract-grain `agg_daily_token_transfer_metrics` to protocol-entity grain. Consumes `gold_protocol_contracts.artemis_protocol_id` directly (no new seed required — the mapping is native to the SCD2 dim, verified via Huntress against `(artemis_chain_id, contract_address) → artemis_protocol_id`).

**File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_metrics_by_entity.sql`.

**Grain:**
```
(block_date, artemis_chain_id, artemis_protocol_id, protocol_code, protocol_name, labeled_transfer_type)
```
`artemis_protocol_id` is the join key. `protocol_code` and `protocol_name` ride as denormalized natural-key columns for consumer convenience (mirror the existing pattern in `gold_protocol_contracts` where those three columns coexist on every row). Do NOT drop them for consumer ergonomics.

**Source composition:**

```sql
WITH contract_grain AS (
    SELECT * FROM {{ ref('agg_daily_token_transfer_metrics') }}
    WHERE {{ build_date_cte_filter('block_date', 7) }}
),
contract_to_entity AS (
    SELECT
        artemis_chain_id,
        contract_address,
        artemis_protocol_id,
        protocol_code,
        protocol_name
    FROM {{ ref('gold_protocol_contracts') }}
    WHERE is_current = TRUE
      AND asset_class = 'stablecoin'
      AND artemis_protocol_id IS NOT NULL  -- contract must have an owning protocol
),
-- ADDITIVE METRICS: SUM from the contract-grain cube. Cheap.
additive AS (
    SELECT
        c.block_date,
        c.artemis_chain_id,
        e.artemis_protocol_id,
        e.protocol_code,
        e.protocol_name,
        c.labeled_transfer_type,
        SUM(c.transfer_volume_usd)      AS transfer_volume_usd,
        SUM(c.transfer_volume_native)   AS transfer_volume_native,
        SUM(c.transfer_count)           AS transfer_count,
        SUM(c.unique_transactions)      AS unique_transactions,
        SUM(c.mint_volume_usd)          AS mint_volume_usd,
        SUM(c.mint_volume_native)       AS mint_volume_native,
        SUM(c.burn_volume_usd)          AS burn_volume_usd,
        SUM(c.burn_volume_native)       AS burn_volume_native,
        SUM(c.release_volume_usd)       AS release_volume_usd,
        SUM(c.release_volume_native)    AS release_volume_native,
        SUM(c.deposit_volume_usd)       AS deposit_volume_usd,
        SUM(c.deposit_volume_native)    AS deposit_volume_native
    FROM contract_grain c
    JOIN contract_to_entity e
        ON c.artemis_chain_id = e.artemis_chain_id
       AND lower(c.contract_address) = lower(e.contract_address)
    GROUP BY 1, 2, 3, 4, 5, 6
),
-- DISTINCT-COUNTS: recompute fresh on the labeled view with an entity join.
-- SUM from contract grain would DOUBLE-COUNT senders active in multiple contracts
-- under the same entity (e.g. USDC + USDP under circle) — see rollup-SQL discipline
-- note below. This is the same pattern as §1.9 rollup cubes.
fresh_dau AS (
    SELECT
        tt.block_date,
        tt.artemis_chain_id,
        e.artemis_protocol_id,
        tt.labeled_transfer_type,
        COUNT(DISTINCT tt.from_address) AS unique_senders,
        COUNT(DISTINCT tt.to_address)   AS unique_receivers
    FROM {{ ref('vw_evm_token_transfers_labeled') }} tt
    JOIN contract_to_entity e
        ON tt.artemis_chain_id = e.artemis_chain_id
       AND lower(tt.contract_address) = lower(e.contract_address)
    WHERE tt.token_asset_class = 'stablecoin'
      AND {{ build_date_cte_filter('tt.block_date', 7) }}
    GROUP BY 1, 2, 3, 4
)
-- Final: join additive + fresh_dau on the matching grain subset.
SELECT
    a.*,
    f.unique_senders,
    f.unique_receivers,
    <hash + freshness columns per §1.1 convention>
FROM additive a
LEFT JOIN fresh_dau f
    ON a.block_date = f.block_date
   AND a.artemis_chain_id = f.artemis_chain_id
   AND a.artemis_protocol_id = f.artemis_protocol_id
   AND a.labeled_transfer_type = f.labeled_transfer_type
```

**Rollup-SQL discipline (applies to this cube too — carried from §A2 ratification):** additive metrics SUM from the contract-grain cube; distinct-count metrics recompute fresh against the labeled view with the entity join. Never SUM `unique_senders` across the contract-to-entity rollup — a sender active in multiple contracts under the same entity (e.g. a wallet holding both USDC and USDP, both under `circle`) would double-count.

**Config:**

```python
{{ config(
    alias="daily_token_metrics_by_entity",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(get_lookback_days(), 'block_date')],
    cluster_by=["block_date", "artemis_chain_id"],
    snowflake_warehouse=warehouse_size,
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    full_refresh=var("allow_full_refresh_token_metrics_by_entity", false),
    on_schema_change="append_new_columns",
    database="CORE", schema="METRICS", group="metrics",
    tags=["metrics", "stablecoin", "entity_grain", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}
```

LARGE incremental warehouse because the `fresh_dau` CTE pays the EOA double-join cost against the labeled view — same driver as §1.1 and §1.9.

**COMPANION PR — `gokustats-back-end`:** `allow_full_refresh_token_metrics_by_entity` Dagster wiring (same pattern as §1.1).

**schema.yml `data_type:` per column** (contract-enforced; mirror §1.1 types): grain columns `varchar` (`artemis_chain_id`, `artemis_protocol_id`, `protocol_code`, `protocol_name`, `labeled_transfer_type`) + `date` (`block_date`); metrics `float`/`number(38,0)` per §1.1 pattern; technical columns per §1.1.

**Row count estimate:** ~2k/day (≈50 stablecoin contracts × ~20 active owning protocols × 2-3 transfer types active per day cross-chain). Tiny relative to §1.1 (~15k/day) or the address-grain cube (~30M/day).

**Cost estimate:** ~$8/yr incremental. The additive CTE scan is trivial (~15k row source). The fresh_dau recompute against the labeled view is the main cost driver — 7-day labeled scan on LARGE ≈ 0.01 cr/run × 365 ≈ $7/yr plus output materialization overhead. Full-refresh ~0.4–0.8 credits.

**SCD2 drift trade-off (documented explicitly so consumers understand the semantic):**

The cube's `artemis_protocol_id` / `protocol_code` / `protocol_name` are resolved via `gold_protocol_contracts.is_current = TRUE` at build time. If a contract is SCD2-reclassified (e.g., `protocol_code` renamed from `tether` → `tether_international` for a rebrand), the next incremental run of the cube re-attributes all matching rows within the 7-day lookback window under the NEW entity. Prior-day rows outside the lookback keep the old entity attribution until the next full-refresh.

This is an accepted trade-off for consumer-convenience queries ("what was `circle` stablecoin volume last month"). For audit-critical point-in-time queries ("what did the dim say about this contract's entity on 2026-01-15"), use the as-of-date variants via `vw_evm_token_transfers_asof` (Phase 3) once those ship. Until then: note the trade-off in the schema.yml description and the catalog row for this cube.

**Tests:**
- `unique` + `not_null` on `metric_hash`.
- `not_null` on all grain columns.
- `dbt_utils.unique_combination_of_columns` on the 6-dim grain.
- `dbt_utils.expression_is_true`: `transfer_volume_usd >= 0`.
- `relationships`: `artemis_protocol_id` → `gold_protocol_contracts.artemis_protocol_id` with `where: is_current = true`, `severity: warn`.
- Rollup-discipline invariant (per §A2, adapted for this cube): assert `SUM(contract_grain.unique_senders) >= entity_grain.unique_senders` over the rollup partition — catches a future refactor that silently switches to sum-from-contract.
- Freshness: `data_through_date <= CURRENT_DATE()`.

**Acceptance criterion:** cube live; `unique_senders` at entity grain equals a fresh `COUNT(DISTINCT from_address)` query against labeled view joined to PROTOCOL_CONTRACTS at the same grain, within count tolerance; §2.5 generator successfully reads this cube; cube incremental runtime ≤60s on LARGE.

### 1.11 Parity sibling cubes — C-vs-B bifurcation

**Purpose.** The metrics mart serves two distinct surfaces simultaneously and the cube family forks accordingly:

- **Production cubes (`agg_daily_token_*` under `nextgen_dbt/models/metrics/cubes/`)** read the NEW gold path (**C** — `gold_coingecko_daily_token_observations`) via `vw_evm_token_transfers_labeled`. NEW gold honors the override-as-enrichment principle ratified in #4227: known prices fill gaps, approximations and fills-of-convenience are out — unknown-price rows emit NULL `amount_usd`.
- **Parity cubes (`parity_agg_daily_token_*` under `nextgen_dbt/models/metrics/parity/`)** read the OLD gold path (**B** — `daily_token_prices_by_chain`). OLD gold preserves legacy-shape pricing including the incidental `MAX(historical, realtime)` aggregation behavior; rows that would be NULL on the production cubes carry B-derived approximations.

The two families are **two products serving two surfaces**, not a reconciliation problem. Production cubes are the canonical consumer surface for nextgen metrics; parity cubes exist so legacy-comparison tests have a one-to-one nextgen mirror with stable shape, surfacing drift between nextgen production data and the legacy macro output where both should converge.

**Three sibling parity cubes (each mirrors a Phase 1.x production cube grain-for-grain):**

| Parity cube | Mirrors | Grain |
|---|---|---|
| `parity_agg_daily_token_transfer_metrics` | `agg_daily_token_transfer_metrics` (§1.1) | `(block_date, artemis_chain_id, contract_address, token_symbol, labeled_transfer_type)` |
| `parity_agg_daily_token_address_metrics` | `agg_daily_token_address_metrics` (§1.2) | `(block_date, artemis_chain_id, from_address, contract_address, token_symbol, labeled_transfer_type)` |
| `parity_agg_daily_token_metrics_chain_token` | `agg_daily_token_metrics_chain_token` (§1.3) | `(block_date, artemis_chain_id, contract_address, token_symbol)` |

**Source-path shape (load-bearing CTE on every parity cube).** Each parity cube reads the same labeled view as its production sibling (preserving identical dim attributes + transfer rows), then strips C-derived columns and re-derives them from B inline:

```sql
with stablecoin_transfers as (
    select
        ttl.* exclude (amount_usd, price_usd),
        ttl.amount_native * b.price as amount_usd,
        b.price                       as price_usd
    from {{ ref('vw_evm_token_transfers_labeled') }} ttl
    left join {{ ref('daily_token_prices_by_chain') }} b
      on ttl.block_date = b.date
     and ttl.chain = b.chain
     and ttl.contract_address = b.contract_address
    where ...
)
```

`SELECT * EXCLUDE (amount_usd, price_usd)` strips C-derived pricing; the inline LEFT JOIN to `daily_token_prices_by_chain` re-derives both columns from B. All other columns (counts, supply-impact flags, dim attributes) flow through unchanged. The result: identical grain + column shape as the production sibling — `metric_hash` values match for the same grain row across the production and parity cubes; `value_hash` differs where B and C prices diverge, which is the load-bearing signal the parity tests consume.

**Watermark + bridge wiring.**
- Each parity cube carries its own watermark under `consumer_model='token_*_metrics_parity'` (`token_transfer_metrics_parity`, `token_address_metrics_parity`, `token_metrics_chain_token_parity`) — independent of the production sibling so the two surfaces can advance at different cadences without interfering.
- The `_sc_detected_contracts` bridge is **shared with production** via `run_svm_stablecoin_detection`. Both production and parity cubes scope detection to the same contract universe — divergence between the two cube families lives in pricing, not in the detected-contracts catchment.
- Same `delete+insert` strategy, same `cluster_by`, same `dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')`, same `protect_from_full_refresh` tag as production siblings.

**Full-refresh gates.** Three parity-specific vars in `nextgen_dbt/dbt_project.yml`:
- `allow_full_refresh_token_transfer_metrics_parity: false`
- `allow_full_refresh_token_address_metrics_parity: false`
- `allow_full_refresh_token_metrics_chain_token_parity: false`

Companion gokustats-back-end wiring identical to production cubes' pattern (`NextgenDbtConfig` field + `vars_dict` passthrough).

**schema.yml.** `nextgen_dbt/models/metrics/parity/schema.yml` enforces full column-level contracts mirroring production shape exactly. `accepted_values` on `labeled_transfer_type` carries the same canonical 14-value enum (sourced from `macros/evm/classify_labeled_transfer_type.sql`).

**Rollout (3 PRs, sequenced):**
1. **PR 1 — parity cubes shipped + populated** (this section's scope). Three sibling cubes land at `parity/`; first scheduled run materializes them empty then populates per the cubes' incremental shape. Cube data validated via the standard chain-scoped backfill pattern (`only_run_chains=['ethereum'] + fully_backfill_chains=['ethereum']`).
2. **PR 2 — parity test source switch.** `compare_<chain>_stablecoin_volume.sql` and `compare_<chain>_consumer_aggregate.sql` parity tests switch from inline legacy-shape recomputation to reading from the parity cubes directly. Single macro change at `compare_stablecoin_volume_for_branch.sql`. Depends on this section's cubes being merged + populated for at least 30 days.
3. **PR 3 — post-soak convergence + decommission framing.** Add chain-grain rollup convergence tests at tighter tolerance (both sides share the same shape post-PR 2). Document the parity cubes as decommission candidates at legacy sunset.

**Decommission posture.** Parity cubes are nextgen mirrors of the legacy gold path; they are not a long-term consumer surface. At legacy decommission they retire alongside `daily_token_prices_by_chain` — the parity surface ceases to exist when the OLD gold path it mirrors is sunset.

**Acceptance criterion.** Three cubes live in `CORE.METRICS` under `parity_agg_daily_token_*` aliases. `metric_hash` matches the production sibling on every shared grain row (same `concat_ws` formula); `value_hash` differs only where B and C prices diverge. Same row-count envelope as the production sibling within ±0.5% (per-chain, per-day). Detection bridge fires identically against the shared `_sc_detected_contracts` table.

### Phase 1 exit criteria (gate to Phase 2)

**Status:** Phase 1 PR-level work SHIPPED — 6 of 6 cube/test PRs (1.1 #3932, 1.2 #3944, 1.3 #3965, 1.7 #3974, 1.9 #3983, 1.10 #3999) + bridges (1.4 #3942) + correctness sweep #4019. Phase 2 cube/test PRs SHIPPED — 2.2 #4007 + 2.3 #4026. Exit-criterion checkboxes below track operational gates (enablement of rollup cubes, parity coverage, Chris sign-off) which advance independently of PR-level completion.

ALL must be TRUE:
- [x] **7 daily cubes shipped + enabled**: `agg_daily_token_transfer_metrics`, `_address_metrics`, `_chain_token`, `_chain`, `_chain_transfer_type`, `_symbol_transfer_type`, `_symbol` (A2-added grain-gap cubes inclusive). Shipped via PRs #3932 (§1.1), #3944 (§1.2), #3965 (§1.3 — 5 grain-gap cubes).
  - The 5 §1.3 grain-gap cubes shipped `enabled=false` in PR #3965 per standing-job-assignment discipline; flipped to `enabled=true` via Wave 1 PR #4100. Phase 1.1 + 1.2 cubes (`agg_daily_token_transfer_metrics`, `agg_daily_token_address_metrics`) shipped enabled by their respective cube PRs (#3932, #3944) without a separate enable-flip.
- [ ] **13 rollup cubes shipped + enabled (Phase 1.9 + 1.10 complete)**: 12 `agg_{weekly,monthly}_token_{transfer_metrics,metrics_*}` time-rollup siblings for each non-address daily cube (§1.9) + 1 `agg_daily_token_metrics_by_entity` spatial-rollup cube (§1.10, source for §2.5 generator). Bolton rollup-SQL discipline (additive SUM, distinct-count fresh) validated on each; rollup-discipline invariant test green.
  - All 13 rollup cubes SHIPPED (PR #3983 ×12 + PR #3999 ×1) but `enabled=false` per standing-job-assignment discipline. Criterion gate is the enable-flip — separate PR pending Chris ratification for prod scheduling.
- [ ] `dim_metric_catalog` live with 18 seed rows.
- [ ] Freshness columns present on every mart, contract-enforced.
- [x] Detection bridge live on `agg_daily_token_transfer_metrics` (§1.4; PR 1.4 merged) + `agg_daily_token_address_metrics` (§1.2; PR 1.2). Sibling watermarks `consumer_model='token_transfer_metrics'` and `consumer_model='token_address_metrics'` advance independently. Bridge-coverage test (`test_asset_class_reclassification_bridge_coverage`) covers the §1.1 cube at severity=error; flips from "green with zero recently-classified contracts" to "exercised coverage" once the first prod reclassification lands after PR #3932.
- [ ] 26-chain × 3-branch parity tests in place at `severity='warn'`; ≥20 chains green.
  - Framework + tests in place via PR #3974 (§1.7); 17 of 26 chains enabled (≥20 target not yet met). 9 chains ship `enabled=false` with `pending_nextgen_mart` tag awaiting nextgen-mart siblings.
- [ ] Weekly Dagster parity run scheduled + producing Slack summary for ≥2 consecutive weeks.
- [ ] 7-day lookback incremental on LARGE measured at <90s for every daily cube; rollup cubes measured at <60s on LARGE.
- [ ] Steady-state credit burn measured ≤ ~5.5 credits/day (≈$3,800/yr ÷ 365 ÷ $2/credit), aligned with DIRECT-EVERYWHERE envelope (A4 rev + A5 ratified 2026-04-23 11:17 UTC). Alternative relative gate: within 30% of plan estimate, flagged to Slydell above that threshold. Original 0.29/day + updated 0.35/day envelopes no longer apply — DIRECT-EVERYWHERE pivot raised the envelope ~10× with Chris's explicit sign-off on the cost-starting-higher-optimize-later tradeoff (follow-up at [#3916](https://github.com/Artemis-xyz/dbt/issues/3916)).
- [ ] **Phase 1.0 macro `build_chain_date_range_pred_filter` shipped + unit tests pass** (see §Rollout plan Phase 1.0; Phase 1.1+ cubes adopt it for bounded date-range backfill).
- [ ] **Each Phase 1 cube has at least one successful backfill run** using the Phase 1.0 macro — except cubes that don't require historical backfill beyond the 7-day first-build lookback (e.g., grain-gap cubes sourced from live labeled-view reads may ship at "current-week-only" state until backfill demand surfaces).
- [ ] **Every chain with legacy stablecoin coverage has passed `test_stablecoin_contract_coverage_<chain>` pre-rollout** (see §Rollout plan §Pre-rollout chain readiness gate). Gate is chain-scoped; chains without legacy coverage skip the test and proceed directly to backfill.
- [ ] **Zero registry gaps flagged open at time of Phase 1 sign-off** — every legacy-known stablecoin contract is represented in `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS` with `asset_class='stablecoin' AND is_current=true` on every chain that has completed rollout.
- [ ] Chris sign-off on Phase 1 complete; ratified in a new synthesis note in `planning/`.

### Expansion path — dropping the cheat filter

The agnostic `token_*` cube family (transfer + supply + fees) is designed to expand beyond stablecoins post-v1. Dropping the `WHERE token_asset_class = 'stablecoin'` cheat filter is the mechanism — it applies uniformly across the full family including `agg_daily_token_supply` and `agg_daily_token_fees` per the Chris 2026-04-23 agnostic-naming extension. This is a production event — not a routine operation. Sequence:

1. **Identify the new asset_class(es) to include.** Example: `governance_token` to cover UNI/AAVE/CRV transfers. Confirm `gold_protocol_contracts.asset_class` enum already has the value + at least one contract tagged.
2. **Scope the expansion per cube.** Often starts with the main cube (`agg_daily_token_transfer_metrics`) + the entity cube; grain-gap cubes and rollup cubes follow in a second wave. Each cube is independently expandable — the cheat filter lives in each cube's own SQL.
3. **Open PR per cube (or bundled per family):** remove the `WHERE token_asset_class = 'stablecoin'` line from the cube's SQL. Widen grain-column docstring on schema.yml to note the cube now carries multiple asset classes. If the expansion requires new `allow_full_refresh_*` or `enable_*_detection` vars, open the gokustats-back-end companion PR alongside.
4. **Invoke the cheat-filter-removal bridge.** In the same PR, the cube's execute-block detection block scans `gold_protocol_contracts` for contracts with `asset_class IN (<old + new>) AND is_current = TRUE` — the bridge populates with the **newly-in-scope** contracts (those whose asset_class was previously filtered out). `incremental_predicates` extend the DELETE to reach historical dates for those contracts.
5. **Full-refresh for complete history.** After the cheat-filter-removal bridge handles the recent lookback-window rows, a controlled `--full-refresh --vars '{"allow_full_refresh_<cube>_metrics": true}'` run materializes the full history under the new scope. Chris signs off on the full-refresh before execution.
6. **Parity tests widen.** Test files in `nextgen_dbt/tests/metrics/compare_{chain}_stablecoin_volume.sql` cover the stablecoin slice only; add sibling test files for the new asset class (e.g. `compare_{chain}_governance_volume.sql`) with the appropriate legacy target. Parity-test tolerance stays at `severity='warn'` during the dual-run window.
7. **Downstream view surfaces.** Consumer views (`vw_stablecoin_breakdown_*`) keep working unchanged — they filter to `token_asset_class='stablecoin'` at query time and ignore the newly in-scope rows. If consumers want governance-token equivalents, add `vw_governance_breakdown_*` views as copy-of-file + swap-the-filter PRs.

**Phase 3+ operation.** Not in scope for v1 or v2. This section exists so future contributors know the expansion mechanism; the bridge macro itself (`create_cheat_filter_removal_bridge`) is implemented when the first expansion lands, not preemptively.

## Rollout plan

The Phase 1 PR sequence ships cubes one at a time. Initial-build backfill for each cube uses a chain-sharded strategy paired with bounded date-range scoping to avoid single-shot full-refresh blast on cubes with >20-credit full-refresh cost (address-grain cube in particular). Ratified by Chris 2026-04-23 as Path B; supersedes any earlier "single-shot full-refresh per cube" assumptions.

### PR-level sequence (updated from prior §"Phase 1 — v1 stablecoin mart" section)

`PR 1.0` (NEW — adds the range-backfill macro; see below) → `PR 1.5` dim_metric_catalog → `PR 1.8` labeled-view chaining audit → `PR 1.1` agg_daily_token_transfer_metrics → `PR 1.4` detection bridge → `PR 1.2` address-grain cube → `PR 1.6` freshness columns (rolled into 1.1/1.2) → `PR 1.3` grain-gap cubes → `PR 1.7` parity tests.

`PR 1.0` is the new prerequisite — the range-backfill macro must ship before `PR 1.1` so every subsequent cube can adopt it without a macro-introduction commit inside its own PR.

### Phase 1.0 — `build_chain_date_range_pred_filter` macro (NEW PR, ships before 1.1)

Scope: minimal interim macro supporting bounded date-range backfill for the Phase 1 cubes. Consolidated multi-mode macro proposal (3-mode dispatch: lookback / self-heal / explicit-range) tracked at [#3917](https://github.com/Artemis-xyz/dbt/issues/3917) — NOT built here; Phase 1.0 is the interim and [#3917](https://github.com/Artemis-xyz/dbt/issues/3917) supersedes it.

**File:** `nextgen_dbt/macros/incremental/build_chain_date_range_pred_filter.sql`

**Signature:**
```jinja
{% macro build_chain_date_range_pred_filter(
    lookback_days,
    fully_backfill_chains=[],
    only_run_chains=[],
    start_date=none,
    end_date=none,
    date_column='block_date',
    target_has_chain_column=true
) %}
```

**Semantics (`chains=` parameter retired in favor of two first-class fleet vars: `fully_backfill_chains` for OR-clause force-backfill, `only_run_chains` for AND-clause partition-pruning):**
- `start_date is none AND end_date is none` → delegates to `build_chain_date_pred_filter(lookback_days, fully_backfill_chains=fully_backfill_chains, only_run_chains=only_run_chains, target_has_chain_column=target_has_chain_column)` (sysdate-relative lookback + optional OR-clause force-backfill + optional AND-clause partition-pruning wrap). Mode A.
- `start_date is not none OR end_date is not none` → emits a bounded predicate: `(dbt_internal_dest.<date_column> BETWEEN <start> AND <end>) AND dbt_internal_dest.chain IN (<only_run_chains>)` when `only_run_chains` is non-empty; `fully_backfill_chains` (when non-empty) appends an `OR dbt_internal_dest.chain IN (<fully_backfill_chains>)` clause inside the AND wrap. Mode C.
- Emits `dbt_internal_dest.` prefix per existing pred-form convention (matches `build_date_pred_filter.sql:59`).
- NULL endpoints: if exactly one of `start_date` / `end_date` is provided, the other defaults to `'1970-01-01'` (if `start_date` missing) or `sysdate()::date` (if `end_date` missing) — enables "everything since T" or "everything up to T" shorthand without manually specifying the other bound.
- **`target_has_chain_column`** (default `true`): explicit caller-side hint declaring whether the target table carries a `chain` column at its grain. When `false`, the macro suppresses both the `fully_backfill_chains` OR-clause and the `only_run_chains` AND-clause — only the date predicate (and bridge OR-clause, if wrapped) is emitted. Required because `incremental_predicates` is rendered at parse time when `execute=False` and `adapter.get_columns_in_relation()` short-circuits to `[]` in that path; schema introspection cannot drive the branch, so the cube declares its grain shape at the call site. Chain-bearing cubes (5 of 7 daily, all rollups, entity, supply, fees) inherit `target_has_chain_column=true` (the default); chainless symbol-grain cubes (`agg_daily_token_metrics_symbol`, `agg_daily_token_metrics_symbol_transfer_type`) pass `target_has_chain_column=false`. Chain scope on chainless cubes is still enforced upstream — the dim subquery driving detection carries `prev.chain` filtering, and the labeled-view CTE applies `LOWER(chain) IN (...)` directly. Without the kwarg, chainless-cube DELETE predicates compile-fail at MERGE time with Snowflake `904 invalid identifier 'DBT_INTERNAL_DEST.CHAIN'`. Same kwarg is threaded identically through `build_chain_date_pred_filter` (Mode A baseline) and `build_stablecoin_contract_date_pred_filter` (bridge wrapper) so all three predicate families share one source of truth.

**Invocation pattern in Phase 1 cube config blocks:**
```jinja
{% set lookback_days = get_lookback_days() %}
{% set backfill_start = var('backfill_start_date', none) %}
{% set backfill_end = var('backfill_end_date', none) %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set only_run_chains = var('only_run_chains', []) %}
{# chain-bearing cubes omit the kwarg (default true); chainless symbol-grain cubes pass target_has_chain_column=false #}

{{ config(
    materialized='incremental',
    incremental_predicates=[
      build_chain_date_range_pred_filter(
        lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains,
        start_date=backfill_start,
        end_date=backfill_end,
        target_has_chain_column=target_has_chain_column
      )
    ],
    ...
) }}
```

Runtime override to invoke bounded backfill: `dbt run --select <cube> --vars '{"only_run_chains": ["ethereum"], "backfill_start_date": "2024-01-01", "backfill_end_date": "2024-07-01"}'` — the predicate becomes `(dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01') AND dbt_internal_dest.chain IN ('ethereum')` for the DELETE step; the CTE filter mirrors it via a sibling `build_chain_date_range_cte_filter` macro (also ships in PR 1.0). Staging CTAS reads the bounded window; DELETE scopes to same window + unique_key IN staging; INSERT writes only the bounded rows.

**Tests:** dbt unit tests mirroring the `test_incremental_pred_cte_buffer_parity` pattern (see `nextgen_dbt/tests/unit/`). Cases cover:
- **Mode A** (no backfill vars): output matches `build_chain_date_pred_filter(lookback_days, fully_backfill_chains=...)` baseline behavior (regression safety).
- **Mode C — bounded range only** (start+end, no chain args): output is exactly `dbt_internal_dest.<col> BETWEEN '<start>' AND '<end>'`.
- **Mode C — bounded range + only_run_chains**: output combines absolute BETWEEN + `AND dbt_internal_dest.chain IN (...)` pruning.
- **Mode C — half-bounded variants + Mode A full-refresh passthrough**: see test file for the full case list.
- **Mode A + only_run_chains**: verifies AND-wrap delegation.
- **Mode C + fully_backfill_chains**: verifies OR-clause widening symmetry with Mode A.
- **Mode A + date_column='week_start_date'**: rollup-cube date_column passthrough; closes #4080's hardcoded-block_date footgun in the Mode A delegated baseline.
- **Mode A + date_column + only_run_chains**: rollup-cube end-to-end shape — month_start_date lookback + chain partition prune emit correctly.
- **Mode A + target_has_chain_column=false**: chainless-cube delegate emits the date predicate only — `fully_backfill_chains` OR-clause and `only_run_chains` AND-clause both suppressed; bridge OR-clause on `dbt_internal_dest.contract_address` preserved when wrapped by `build_stablecoin_contract_date_pred_filter`. Regression-locks the Snowflake `904 invalid identifier 'DBT_INTERNAL_DEST.CHAIN'` footgun observed on the symbol-grain cubes' first ETH build.
- **Mode C + target_has_chain_column=false**: chainless-cube bounded-range path emits `dbt_internal_dest.<date_column> BETWEEN '<start>' AND '<end>'` with no chain references, regardless of `only_run_chains` / `fully_backfill_chains` value.

**Acceptance criterion:** macro ships; ten unit-test cases pass; Phase 1.1+ cubes adopt it from the first commit of each cube's PR (not as a follow-up). The `get_lookback_days()` invocation convention stays intact — backfill vars are additive, not replacement for the lookback-only Mode A path.

**Path A — chain-scope parity at CTE level (Chris ratify msg 902, post Phase 0 merges):**
After Phase 0 #1 (H1 deprecation, PR #4081) the chain-scope vars work at the predicate level
but the source CTEs still read all-chain rows from the labeled view, so `--vars
'{"only_run_chains": ["ethereum"]}'` against an existing-table cube would stage non-ETH rows
that the chain-scoped DELETE wouldn't reach — producing duplicate `metric_hash` rows on
excluded chains under `delete+insert`. Path A closes this gap by adding inline CTE-level
chain filters across all 22 cubes (10 daily + 12 rollup):

- `fully_backfill_chains` widens staging via `OR LOWER(chain) IN (...)` *inside* the
  date-filter OR-group (mirrors core/evm `build_chain_date_cte_filter` semantic).
- `only_run_chains` restricts staging via `AND LOWER(chain) IN (...)` *outside* the
  date+bridge OR-group, so chain scope binds across the lookback window AND
  bridge-detected contracts (AND-before-OR precedence trap avoided by lifting the AND
  clause out of the inner wrap).

A small helper macro `build_chain_in_clause(chains, chain_column='chain', table_alias=none)`
formats the `LOWER(chain) IN (...)` fragment uniformly across cubes; cubes apply the inline
`{% if ... %}` Jinja conditional pattern documented in the helper's docstring. Per-cube
inline rather than a single chain-CTE-filter macro, because cube CTE structure varies
(with/without bridge, with/without asset_class filter, single-CTE vs entity/fees
multi-CTE) — the inline pattern composes cleanly with each variant.

Rollup cubes (Phase 1.9 — twelve weekly+monthly) also gain proper chain-scoping in this
PR. Pre-Path A, rollups called `build_date_pred_filter(lookback_days, 'week_start_date')`
which had no chain-handling at all (vars were declared at top of file but threaded into
nothing). Path A swaps to `build_chain_date_range_pred_filter(... date_column='week_start_date')`
and adds the same CTE-level chain filter to both source CTEs (additive read from daily
sibling cube + fresh_dau read from labeled view). Closes follow-up issue #4080.

### Pre-rollout chain readiness gate

Before backfill is kicked off for chain X, verify that every stablecoin contract utilized in legacy stablecoin metrics is represented in `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS` with `asset_class='stablecoin' AND is_current=true`. Gaps in the registry produce silent under-coverage in nextgen — the v1 cheat filter `WHERE token_asset_class='stablecoin'` excludes any contract not classified as stablecoin in the dim.

Legacy sources to cross-check, per chain:
- `dbt/models/staging/<chain>/fact_<chain>_stablecoin_contracts.sql` — primary registry source used by the legacy stablecoin breakdown family.
- Inline hardcoded contract lists in existing parity tests `nextgen_dbt/tests/core/evm/compare_<chain>_stablecoin_volume.sql` (these lists drift — Bolton §5a flagged; Phase 1.7 parameterizes them via `get_stablecoin_contracts()` reading PROTOCOL_CONTRACTS directly, which tightens the loop).
- Any legacy macro referencing `<chain>_stablecoin_*` contract lists (grep `dbt/macros/stablecoins/` for hardcoded address tables).

**Check mechanism**

Ship a dbt test — `nextgen_dbt/tests/metrics/test_stablecoin_contract_coverage_<chain>.sql` — parameterized per chain via a macro:

```sql
{% test stablecoin_contract_coverage_for_chain(chain) %}
WITH legacy_contracts AS (
    SELECT DISTINCT lower(contract_address) AS contract_address
    FROM {{ source('legacy', 'fact_' ~ chain ~ '_stablecoin_contracts') }}
),
registry_contracts AS (
    SELECT lower(contract_address) AS contract_address
    FROM {{ ref('gold_protocol_contracts') }}
    WHERE chain = '{{ chain }}'
      AND asset_class = 'stablecoin'
      AND is_current = true
)
SELECT l.contract_address
FROM legacy_contracts l
LEFT JOIN registry_contracts r USING (contract_address)
WHERE r.contract_address IS NULL
{% endtest %}
```

Fails when the left-anti-join returns rows. Each returned row is a legacy-known stablecoin contract absent from the nextgen registry. Severity `error` pre-rollout; downgrade to `warn` once the chain reaches steady-state (the §1.7 universe-drift diagnostic test becomes the steady-state signal — legal tolerance for incidental lag).

For chains where legacy has no `fact_<chain>_stablecoin_contracts` model (e.g., chains we didn't cover in legacy), the test skips — no gate, because no legacy coverage to match against.

**Remediation path when test fails**

1. Identify gap contracts from test output.
2. Submit a PR to the `PROTOCOL_CONTRACTS` source (gokustats-back-end ingestion or the relevant dim-source repo) classifying the missing contracts as stablecoin.
3. Wait for `PROTOCOL_CONTRACTS` to refresh (next scheduled run of the dim).
4. Rerun the coverage test; confirm green.
5. Proceed with chain backfill.

**Gate sequence per chain**

1. Coverage test green for chain X.
2. Backfill `agg_daily_token_transfer_metrics` for chain X with `--vars '{"only_run_chains": ["X"], "backfill_start_date": "...", "backfill_end_date": "..."}'` (Phase 1.0 macro invocation per §Initial-build backfill strategy).
3. Proceed through remaining Phase 1 cubes for chain X (address-grain, grain-gap, rollups, entity) in the PR-level sequence order.
4. Parity test warning-free for chain X for 14 days.
5. Chain X reaches steady-state per the existing three-gate criterion (backfill closed + 7d green incrementals + 14d parity warn-free).

**Roll-out cadence**

One chain at a time. Ordering:

1. **Ethereum first** — highest consumer demand + densest legacy parity-test coverage to validate against. Anchors the rollout correctness bar.
2. **Top-5 by stablecoin volume** — polygon, arbitrum, bsc, optimism, base. Each independent chain × cube combination is a discrete rollout unit; no cross-chain serial dependencies.
3. **Remaining chains** — in order of business priority. Non-EVM chains (solana, tron, ton, etc.) roll later per §Known v1 gaps item 8 (SVM-sibling mart dependency).

Each chain's rollout runs through the full gate sequence independently; a stuck chain (e.g., a registry gap that takes time to close upstream) does NOT block other chains from proceeding. The coverage test is chain-scoped, the backfill invocation is chain-scoped, and the parity test is chain-scoped — rollout state is tracked per chain × cube, not as a monolith.

### Initial-build backfill strategy (per cube)

Each cube's first-day deployment:

1. **Merge cube PR** — first `dbt run` creates the table via first-build path (`is_incremental()=False`), populates 7-day lookback window only.
2. **Schedule a backfill plan** if historical coverage is required (address-grain + entity cubes are the likely candidates; main cube + grain-gap cubes may ship at 7-day depth and backfill on demand).

**For cubes with full-refresh cost > 20 credits** (primarily `agg_daily_token_address_metrics` per Slydell full-refresh budget table, upper-bound 15–25 credits; potentially higher if output >3 TB):
- Use chain-sharded + date-chunked backfill via the Phase 1.0 macro.
- **One chain at a time, 3–6 month windows per run:**
  ```
  dbt run --select agg_daily_token_address_metrics \
    --target prod \
    --vars '{"only_run_chains": ["ethereum"], "backfill_start_date": "2024-01-01", "backfill_end_date": "2024-07-01"}'
  ```
- **Warehouse:** 2XL for large windows (via `override_warehouse` var or `allow_full_refresh_<cube>=true` triggering the prehook 2XL branch); downsize to LARGE once steady-state reached.
- **Progress tracking:** via `CORE.REGISTRY.metadata_recency` (watermark-based; synced_through_ts advances as runs complete) + a backfill-run-log table (optional — file as follow-up if the existing registry semantics are insufficient for auditing chain × date-range completion).
- **Idempotency:** re-running the same `only_run_chains` + `backfill_start_date` + `backfill_end_date` combination is safe — MERGE on `unique_key=metric_hash` upserts identical rows, `value_hash` surfaces changes if upstream data shifted.

**For cubes with full-refresh cost ≤ 20 credits** (chain-grain grain-gap cubes + rollup cubes per Slydell measurement; 4XL full-refresh expected < 10 credits each pending empirical re-measure):
- Single-shot `dbt run --full-refresh --vars '{"allow_full_refresh_<cube>": true}'` on 4XL — no chunking needed.
- Complete in one shot; no chain sharding required.

**For cubes that don't require historical backfill** (grain-gap cubes that downstream consumers only query at current-week grain; the `dim_metric_catalog`):
- Skip backfill entirely. 7-day first-build window is sufficient; depth accrues via the daily incremental going forward.

### Steady-state signal

A cube reaches steady-state after ALL three:

1. **Last backfill window closes** — no outstanding chain × date-range chunks pending.
2. **7 consecutive days of scheduled incremental runs green** — no pipeline errors, watermark advancing, target table row counts consistent with expected daily growth.
3. **Parity test warning-free for 14 days** — tolerance per Bolton §5 discipline; `severity='warn'` on the weekly Dagster parity run produces no warning cluster for the cube being rolled out.

After steady-state is reached, the cube is "done" — advance to the next cube's PR in the sequence. Rolling a cube forward does NOT require all prior cubes to be steady-state (no serial blocker); but the PR-level sequence above ensures the dependency graph stays valid (e.g., §1.10 entity cube reads §1.1 main cube, so §1.1 must ship first).

### Rollout risk mitigations

1. **Per-cube rollback** (primary lever during rollout): `enabled=false` + downstream consumer-communication pattern per §Rollback mechanisms (Porter runtime-risk 5 resolution). Each cube is independently rollbackable; rolling back a cube mid-rollout does not disable other cubes. The `is_rolled_back` signal column + sentinel view + Dagster parity-asset disable are mandatory companions.
2. **Cost overrun** — if a backfill run exceeds 2× its projection (e.g., a `agg_daily_token_address_metrics` chain × 6-month window that projected 15 credits actually consumes >30 credits), pause the remaining backfill queue + escalate to Chris. Root-cause via `SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY` before resuming. Policy: if any chain × window consumes >50 credits, require engineering approval before proceeding to the next.
3. **Parity drift** — the weekly parity asset (§1.7) runs against both legacy + nextgen during the rollout window; warnings route to `#data-platform` per Porter finding + Slack formatter. Drift > tolerance (0.1% on volumes, `MAX(0.01%, 1)` on distinct-counts, 30% on artemis branch) signals either a rollout regression or legitimate nextgen-vs-legacy divergence; triage via §1.7 §Universe-drift diagnostic test + the shadow-parity invariant (§1.9 SB1 redesign).
4. **Detection bridge first-build** (Porter runtime-risk 2 resolution): registry initialization `int_metadata_recency.sql` pre-run handles the no-prior-watermark case; `allow_full_refresh_<cube>=true` bypass is the escape hatch if the bridge misbehaves in an unexpected way. Runbook: registry init is an operator-invoked step before first incremental — not a silent automatic fallback; documented in §1.4 operator runbook.
5. **Universe drift at cutover** — the §1.7 universe-drift diagnostic test (`stablecoin_universe_drift.sql`) gates the cutover sign-off. Large asymmetric drift signals either a dim-propagation lag or a genuine rollout bug; both require investigation before legacy decommission.
6. **Registry drift during rollout** — if `PROTOCOL_CONTRACTS` loses a stablecoin contract between coverage-test pass and chain steady-state (SCD2 reclassification flipping `asset_class` away from `'stablecoin'`, or outright deletion), the 14-day parity window catches the drift — nextgen silently excludes the dropped contract while legacy keeps counting it, surfacing as a parity diff above tolerance. Mitigation: restart the chain's rollout from §Pre-rollout chain readiness gate — the coverage test rerun identifies the dropped contract; root-cause in `PROTOCOL_CONTRACTS` upstream before resuming backfill.

### Future consolidation

- **Date-macro consolidation** (3-mode dispatch: lookback / self-heal / explicit-range) tracked at [#3917](https://github.com/Artemis-xyz/dbt/issues/3917). The Phase 1.0 `build_chain_date_range_pred_filter` macro is the interim. Consolidation supersedes it — migrates Phase 1 cubes to the consolidated 3-mode form once [#3917](https://github.com/Artemis-xyz/dbt/issues/3917) ships, with a macro-alias compatibility layer to avoid a cube-level PR cascade.
- **Derive-path optimization for cost reduction** tracked at [#3916](https://github.com/Artemis-xyz/dbt/issues/3916). The DIRECT-EVERYWHERE read path is v1; derivation adds later if observed perf data justifies it (trigger conditions per the issue: cost drift > 30%, query latency > 10s, or warehouse queue contention > 90-min daily build).

## Phase 2 — supply + fees + docs + EZ_* generator

PR sequence:

```
PR 2.1 VW_ADDRESS_BALANCES_LABELED column-dup schema fix (BLOCKING 2.2; gokustats)
PR 2.3 agg_daily_token_fees                          (independent of 2.1, can land in parallel)
PR 2.2 agg_daily_token_supply                         (gated on 2.1)
PR 2.4 nextgen_dbt/models/metrics/CLAUDE.md                (docs, can land any time in phase)
PR 2.5 EZ_*_METRICS generator via Akhil catalog YAML       (last — consumer-surface work)
```

### 2.1 VW_ADDRESS_BALANCES_LABELED column-dup schema fix

**Owner:** Samir (pipeline / gokustats). **Bolton flagged** the anomaly.

**Problem (Bolton §6a):** `DAILY_CREDITS_RAW`, `DAILY_DEBITS_RAW`, `DAILY_NET_FLOW_RAW`, `BALANCE_RAW`, `BALANCE_NATIVE`, `DAILY_CREDITS_NATIVE`, `DAILY_DEBITS_NATIVE`, `DAILY_NET_FLOW_NATIVE` each appear TWICE with different types (`FIXED(38,0)` vs `REAL`). Either upstream column collision or view-definition bug. A supply cube on top of this errors at dbt compile or silently picks wrong type.

**Remediation:** upstream gokustats review + view-definition rewrite. Out of dbt scope — a pipeline-side fix. Samir owns.

**Acceptance criterion:** `DESCRIBE VIEW SNOWFLAKE.GOLD.EVM.VW_ADDRESS_BALANCES_LABELED` returns each column exactly once, with a single type. Bolton signs off on the REAL-vs-FIXED resolution — either drop to REAL throughout, or cast explicitly at view boundary.

### 2.2 `agg_daily_token_supply` cube

**Status:** supply cube implemented in PR 2.2 (#4007), shipped `enabled=false`. Companion `gokustats-back-end` PR #5454 wired `allow_full_refresh_token_supply`. §2.1 unblock confirmed in PR #4007 body — `VW_ADDRESS_BALANCES_LABELED` column-dup resolved upstream.

**Owner:** Peter (dbt) + **Bolton** (column semantics, doc blocks for `release` vs `deposit` definitions).

**File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_supply.sql`

**Grain:** `(block_date, artemis_chain_id, contract_address, token_symbol)`

**Metrics:** `supply_usd`, `supply_native`, `p2p_supply_usd`, `p2p_supply_native` (latter two filtered on `IS_WALLET`), `holder_count`, `p2p_holder_count`.

**Source:** `vw_evm_address_balances_labeled WHERE token_asset_class = 'stablecoin'`.

**Warehouse:** `NEXTGEN_EVM_LARGE` incremental / `NEXTGEN_EVM_4XL` full-refresh (balances labeled has same EOA double-join cliff).

**Config inherits the §1.1 ratified shape** — `contract={"enforced": true}`, `on_schema_change="append_new_columns"`, `full_refresh=var("allow_full_refresh_token_supply", false)`, freshness columns populated via SELECT, `metric_hash` formula per §1.1 convention, schema.yml entries include explicit `data_type:` per column.

**COMPANION PR — `gokustats-back-end`:** `allow_full_refresh_token_supply` Dagster wiring (same pattern as §1.1's companion).

**Cost estimate:** ~0.03 credits/day = ~$22/year. Full-refresh ~0.5–0.8 credits. Slydell validates before shipping.

**Tests:** standard invariant + parity battery; parity vs legacy `stablecoin_supply`, `p2p_stablecoin_supply` from `stablecoin_breakdown()` macro.

**Acceptance criterion:** supply cube matches legacy within 0.1% on the 10 baseline chains; `holder_count` matches within 0 (both source the same balances table).

### 2.3 `agg_daily_token_fees` cube

**Status:** fees cube implemented in PR 2.3 (#4026), shipped `enabled=false` per standing-job-assignment discipline. Companion gokustats-back-end PR #5455 wired `allow_full_refresh_token_fees`. Detection bridge OMITTED at chain-grain (mirror of §1.3 pattern; the chain-grain target has no `contract_address` column the bridge OR-clause could reference). FINAL Phase 2 cube — only enable-PRs remain. Joanna I-item closure check: §2.3 closes ZERO Joanna I-items; per-token fee attribution (Joanna N4) is the explicit known gap remaining (item 11 in §"Known v1 gaps"), out-of-scope for v1.

**Owner:** Peter (dbt) + **Bolton** (definition review).

**Independent of 2.1** — reads from `vw_evm_transactions_labeled`, which is unaffected by the balances schema anomaly.

**File:** `nextgen_dbt/models/metrics/cubes/agg_daily_token_fees.sql`

**Grain:** `(block_date, artemis_chain_id)`

**Metrics:** `fees_usd`, `fees_native`, `avg_fee_usd`, `avg_fee_native`, `median_fee_usd`, `median_fee_native`.

**Warehouse:** `NEXTGEN_EVM_MEDIUM` incremental (no distinct-address counts, no EOA spill). 2XL full-refresh (13.8 TB FACT_TRANSACTIONS source).

**Config inherits the §1.1 ratified shape** — `contract={"enforced": true}`, `on_schema_change="append_new_columns"`, `full_refresh=var("allow_full_refresh_token_fees", false)`, freshness columns populated via SELECT, `metric_hash` formula per §1.1 convention, schema.yml entries include explicit `data_type:` per column.

**COMPANION PR — `gokustats-back-end`:** `allow_full_refresh_token_fees` Dagster wiring (same pattern as §1.1's companion).

**Cost:** ~0.05 credits/day = $37/year. Full-refresh ~1.7–2.0 credits.

**Tests:** parity vs legacy `get_stablecoin_fees` + `fact_<chain>_stablecoin_fees` per chain.

**Acceptance criterion:** chain-level daily fees match legacy within 0.1%.

### 2.4 `nextgen_dbt/models/metrics/CLAUDE.md`

**Owner:** Peter + **Bolton** + **Joanna** (three-lens doc).

**File:** `nextgen_dbt/models/metrics/CLAUDE.md`

**Content outline** (mirrors density + tone of `nextgen_dbt/models/core/evm/CLAUDE.md`):
- Folder structure (stablecoins/, p2p/, transactions/, activity/).
- The thin-mart-on-fat-views thesis stated up-front.
- Two read paths: thin-grain slices (chain/symbol/transfer_type) → cube; thick slices (app/cat/subcat) → labeled view directly.
- Naming rules: `agg_<grain>_<family>_<noun>`, `vw_<family>_breakdown_<slice>`, never per-chain.
- Cube shape requirements (5-dim grain max default, `metric_hash` PK, `value_hash` change-detect, freshness columns, `cluster_by(block_date, artemis_chain_id)`, LARGE warehouse when reading labeled views).
- Detection bridge pattern (when + why).
- Parity test battery expectations.
- Anti-patterns explicitly called out: per-chain models, WIDE materialization on high-cardinality dims, pre-filtering at staging, fattening the cube to serve every grain (Q6c).
- Pointer to `dim_metric_catalog` as the discoverability entry point.

**Acceptance criterion:** a future contributor reading only CLAUDE.md + `dim_metric_catalog` can write a correct new cube (e.g., for a non-stablecoin token family) without re-reading synthesis or lens docs. Validated via a "cold read" by a fleet engineer not on Phase 1.

### 2.5 `EZ_*_METRICS` generator via Akhil catalog YAML pattern

**Owner:** Joanna (consumer surface) + **Akhil** (pattern author).

**Source (A3 ratification 2026-04-23):** `CORE.METRICS.DAILY_TOKEN_METRICS_BY_ENTITY` — the Phase 1.10 entity-grain cube. The generator reads this LONG cube (one row per `(block_date, artemis_chain_id, artemis_protocol_id, labeled_transfer_type)`) and produces per-entity WIDE views via Akhil's catalog YAML pattern. Generator scope for Phase 2 v1 is stablecoin entities only — derived from the stablecoin-family cubes. Non-stablecoin `EZ_*_METRICS` (equities-flavored `EQ_CIRCLE_METRICS`, etc.) are out of v1 scope; they follow when the equity-family cubes land post-v1.

**Files:**
- `nextgen_dbt/macros/metrics/generate_ez_metrics_view.sql` — NEW macro that materializes a per-entity WIDE view from `agg_daily_token_metrics_by_entity` + a YAML metric list. `entity_id` argument resolves to a filter on `artemis_protocol_id` inside the generated SELECT.
- `nextgen_dbt/seeds/ez_metric_catalog.yml` (or per-entity `.yml`) — Akhil's catalog pattern.
- Per-entity generated views under `nextgen_dbt/models/metrics/ez/ez_{entity}_metrics.sql` — one file per entity, each file a single `{{ generate_ez_metrics_view('entity_id') }}` call.

**Scope for v1:** generator + top-10 most-coupled entities from the legacy `EZ_*_METRICS` surface (list delivered by Joanna in the scrutiny pass). Remaining 171 entities migrate in a follow-up sprint.

**Top-10 entities for v1 cutover (Joanna-ratified, ranked by Slack mention frequency, downstream coupling, and external customer tie-in):**

| # | `artemis_id` | Primary driver |
|---|---|---|
| 1 | `tether` | Most-cited stablecoin; Andrew bi-weekly headline; `#artemis-tether-support` channel |
| 2 | `usdc` | Circle IR partnership; "Tether on TRON flipped Ethereum" narrative |
| 3 | `circle` | CRCL equity tied to USDC supply |
| 4 | `rlusd` | Ripple bi-weekly deck; Aave/Curve/Euler protocol-balance customer asks |
| 5 | `dai` / `sky` / `usds` | USDS tokenized-treasury narrative |
| 6 | `ethena` (USDE) | Recurring in Andrew bi-weeklies; Ethena → PYUSD reconfig |
| 7 | `pyusd` | PayPal IR; USDAI integration storyline |
| 8 | `usdg` | RLUSD-vs-USDG comp ask; OKX yield-seeking narrative |
| 9 | `paxg` / `xaut` | Explicit Tether-team request 2026-02-17, landed 2026-04-03 |
| 10 | `fdusd` / `sofiusd` | Corporate/bank-issued stablecoins; Jon Ma → Milo sofiusd ask 2026-04-16 |

Equity-flavored entities (`paypal`, `microstrategy`, `bmnr`) push to a "Phase 2.5b — equity-flavored EZ_*" follow-up since `EQ_` prefix + fiscal-period grain diverges from the stablecoin shape.

**Source-table dependency — §A3 RATIFIED 2026-04-23 as Option 1:** the generator sources from `CORE.METRICS.DAILY_TOKEN_METRICS_BY_ENTITY` (the Phase 1.10 entity-grain cube). `PROTOCOL_CONTRACTS` provides the native `(artemis_chain_id, contract_address) → artemis_protocol_id` mapping, so no dim_entity_to_contracts seed is required. The generator macro's `entity_id` argument resolves to a filter on `artemis_protocol_id` inside the generated SELECT. See §1.10 for the cube spec.

**Cost:** generator is compile-time; runtime views are cheap GROUP BYs on the cube. ~$5/yr incremental.

**Acceptance criterion:** top-10 entities generate views that match legacy `EZ_<entity>_METRICS` schema within 99% on column coverage and 0.1% on numeric values.

### Phase 2 exit criteria (gate to Phase 3)

- [ ] VW_ADDRESS_BALANCES_LABELED schema anomaly resolved.
- [ ] Supply + fees cubes live, passing parity.
- [ ] `metrics/CLAUDE.md` committed + "cold read" validated.
- [ ] EZ_*_METRICS generator live; 10 entities cut over.
- [ ] Phase 2 incremental cost ≤$150/yr (supply ~$22, fees ~$37, generator ~$5; headroom).

## Phase 3 — AS_OF variants + sybil (dependency-gated)

**Blocked on:** SCD2 `dim_addresses` initiative — out-of-scope-for-this-plan. Phase 3 cannot ship until that upstream work completes. Reference: Chris has the SCD2 dim_addresses work in flight; tracked separately.

### 3.1 `VW_*_LABELED_AS_OF` variants

**Dependency:** SCD2 `dim_addresses` must be live with a stable `effective_start_ts` / `effective_end_ts` + `is_current` model across the address-label dim.

**Scope (reference only):** mirror `VW_TOKEN_TRANSFERS_ASOF` / `VW_DECODED_EVENTS_AS_OF` patterns for the LABELED views — consumers specify an `as_of_date` parameter, joins resolve against the SCD2 dim as-of that date.

**Consumer win:** Joanna §5 #4 — historical charts read 6-month-old numbers with 6-month-old labels, not today's labels. Fixes the silent-staleness bug on every historical metric.

**Mart impact:** the 4 Phase 1 cubes + 2 Phase 2 cubes gain an optional `as_of_date` parameter source path. Most consumer queries keep using the non-AS_OF variants; analytics re-runs against the AS_OF variant for auditable historical correctness.

### 3.2 Sybil-filter support

**Dependency:** `dim_evm_sybil_addresses` upstream. Currently fragmentary (some chains only). Requires a cross-chain normalization pass before it's mart-consumable.

**Scope (reference only):** add `is_sybil_filter_applied BOOLEAN` column variant + a `sybil_filtered` flag on every cube. Analytics can filter `WHERE is_sybil = false` for customer-facing DAU/DAA metrics.

**Consumer win:** Joanna §5 #5 — "DAA excluding bots" becomes a one-line query.

### Phase 3 entry criterion (what unblocks)

- [ ] SCD2 `dim_addresses` marked production-ready by Chris.
- [ ] `dim_evm_sybil_addresses` cross-chain coverage ≥80% of 26 chains.
- [ ] Phase 2 exit criteria all true.

## Parity testing strategy

Extends Bolton §5 verbatim + Phase 1.7. Three layers, plus the C-vs-B source-path bifurcation in §1.11 that supplies Layer 2's nextgen-side legacy-comparison values via parity sibling cubes (PR 2 of the §1.11 rollout switches Layer 2 to read parity cubes directly instead of recomputing legacy-shape pricing inline per test).

**Layer 1 — invariant tests (every cube, every build):**
- `unique` + `not_null` on `metric_hash` + grain columns.
- `dbt_utils.unique_combination_of_columns` on grain.
- `dbt_utils.expression_is_true` on sign constraints (volumes ≥ 0) + semantic invariants (mints only under mint-like transfer types).
- `relationships` on FK columns: `from_address` → `eoa_addresses.address` scoped via `where:` to EOA-emitting transfer types (`p2p`, `wallet_to_contract`, `cex_deposit`, `cex_withdrawal`); `artemis_protocol_id` → `gold_protocol_contracts.artemis_protocol_id` on the entity cube. The `token_symbol` ↔ `gold_protocol_contracts.token_symbol` boundary carries **no Layer 1 integrity check by design**: `token_symbol` is a display column sourced from the CoinGecko price feed (`symbols` field, lowercased — e.g. 'usdt') while the dim is case-preserved upstream ('USDT') with a ~20-symbol secondary coverage gap, so a `relationships` test there is structurally guaranteed to fail or warn (Bolton I6). FK joins to `gold_protocol_contracts` use `contract_address + chain`. Replacement integrity signal on the price-feed ↔ dim symbol boundary is a periodic audit cadence rather than a build-time test, tracked at #4122 §Item 3 — a future dim regression that grows the coverage gap or broadens the case-mismatch surface will not produce a Layer 1 signal until the audit lands.
- Freshness: `data_through_date <= CURRENT_DATE()`.
- **Rollup-discipline SHADOW-parity invariant (redesigned 2026-04-23 per Bolton SB1, superseding the original `SUM(daily) >= rollup` inequality):** for any rollup cube with a `unique_senders` or `unique_receivers` column, compare the cube's value to a FRESH shadow `COUNT(DISTINCT from_address)` / `COUNT(DISTINCT to_address)` computed at test time against `vw_evm_token_transfers_labeled` at the SAME rollup grain. Assert equality within `MAX(1%, 1 absolute)` tolerance. The original `SUM(daily) >= rollup` inequality was mathematically inert — it passes equally for a correctly-computed rollup (where rollup.unique_senders < SUM(daily) because senders active on multiple days deduplicate) AND for a broken sum-from-daily rollup (where rollup.unique_senders = SUM(daily)). The shadow-parity check is the load-bearing test: broken sum-from-daily implementations produce `rollup.unique_senders = SUM(daily)` which exceeds the fresh shadow, causing the equality test to fail. See §1.9 test spec for the exact SQL shape.

**Layer 2 — parity tests (weekly Dagster, `severity='warn'`):**
- 26 chains × 3 branches × 5 metrics = 390 diff tests.
- Tolerance:
  - Volumes (`all`/`p2p` branches): 0.1% relative.
  - Counts from same block source (`transfer_count`, `unique_transactions`): 0 absolute.
  - Derived distinct-counts (`unique_senders`, `unique_receivers`): `MAX(0.01% relative, 1 absolute)` — allows ±1 floor for day-boundary dedup-timing differences across independent pipelines (Bolton I4). 0-absolute is too strict for derived counts where nextgen and legacy pipelines dedup at different moments.
  - `artemis` branch tolerance: **30% relative** per Review-pass §A1 (ratified 2026-04-23, Option B deprecate). Loose safety net expecting nextgen > legacy; flags only directional surprises or outlier magnitudes.
- Parameterized contract list via `get_stablecoin_contracts()` macro — no inline drift.
- Tests ship with explicit `snowflake_warehouse='NEXTGEN_EVM_MEDIUM'` — do not inherit XL from existing tests.
- Weekly Dagster asset flips `run_legacy_comparison=true`; posts summary to `#data-platform`.

**Layer 3 — cutover gate (one-shot, per cutover event):**
- Row-by-row full-refresh compare per chain × branch × metric.
- Threshold: ≥99.9% row match on volumes, 100% on counts.
- Result stored as dbt snapshot `nextgen_dbt/snapshots/metrics_cutover_audit.sql`.
- Chris countersigns before legacy decommission.

**Test files introduced:**
- `nextgen_dbt/tests/metrics/compare_{chain}_stablecoin_volume.sql` × 26
- `nextgen_dbt/macros/metrics/compare_stablecoin_volume_for_branch.sql`
- `nextgen_dbt/macros/metrics/get_stablecoin_contracts.sql`
- `nextgen_dbt/tests/metrics/stablecoin_bridge_coverage.sql`
- `nextgen_dbt/tests/metrics/test_cube_unique_sender_correctness.sql` — asserts each cube's `unique_senders` matches fresh query on labeled view at its own grain.
- `artemis-dagster/dagster_artemis/assets/dbt_parity.py` — weekly schedule.

## Cost envelope

Slydell §7 + scrutiny-pass EXPLAIN (2026-04-22) numbers are authoritative. **Numbers below reflect the DIRECT-EVERYWHERE read path** (A4 revised + A5 ratified 2026-04-23 11:17 UTC). A2 + A3 ratifications expanded the cube surface: 3 new daily grain-gap cubes (§1.3 A2) + 12 weekly/monthly rollup cubes (§1.9 A2) + 1 entity-grain cube (§1.10 A3). Chris's explicit tradeoff: "OK with cost starting higher and optimizing later — derivation pattern (A4 revised, A5 ratified) moves to follow-up issue [#3916](https://github.com/Artemis-xyz/dbt/issues/3916)." Any deviation >30% flagged for Slydell review.

**Phase 1 steady-state (daily refreshes on recommended warehouses):**

| Cube | Warehouse | Daily credits | Yearly |
|---|---|---|---|
| agg_daily_token_transfer_metrics (7d lookback) | LARGE | 0.089 | $65 |
| agg_daily_token_address_metrics (7d) | LARGE | 0.089 | $65 |
| agg_daily_token_metrics_chain_token (direct, §A4 rev) | LARGE | 0.089 | $65 |
| agg_daily_token_metrics_chain (direct, §A4 rev) | LARGE | 0.089 | $65 |
| agg_daily_token_metrics_chain_transfer_type (A2-added, direct, §A4 rev) | LARGE | 0.089 | $65 |
| agg_daily_token_metrics_symbol_transfer_type (A2-added, direct, §A4 rev) | LARGE | 0.089 | $65 |
| agg_daily_token_metrics_symbol (A2-added, direct, §A4 rev) | LARGE | 0.089 | $65 |
| dim_metric_catalog | MEDIUM | trivial | <$5 |
| Parity test weekly Dagster (MEDIUM, mart + legacy-staging sources) | MEDIUM | 0.87/week | $90 |
| **Phase 1 daily-cube + parity total** | | | **~$545/year** |

**Phase 1.9 + 1.10 rollup cubes (direct per §A5 ratified 2026-04-23 11:17 UTC):**

Rollup cube daily credit math (Slydell EXPLAIN-corrected 2026-04-22, after `seconds × 8/3600` fix):
- Weekly rollup: 49-day labeled scan ≈ 622 GB → ~109s on LARGE → 0.242 cr/run × 365 = ~$177/yr per cube, rounded to ~$260/yr per cube with headroom for DAU-recompute + additive SUM.
- Monthly rollup: 92-day labeled scan ≈ 1,209 GB → ~211s on LARGE → 0.469 cr/run × 365 = ~$342/yr per cube, also rounded to ~$260/yr average across weekly+monthly siblings for a simple per-cube cost figure in the envelope. (Individual monthly cubes run hotter than weekly; the per-cube average is $260/yr and the 12-cube subtotal uses that.)
- Entity cube: 7-day labeled scan ≈ 229 GB → ~40s on LARGE → 0.089 cr/run × 365 = ~$65/yr (same as §1.1 — entity join is 90 KB broadcast, zero marginal cost over §1.1 scan).

| Cube family | Warehouse | Lookback | Yearly per cube | Cubes | Subtotal |
|---|---|---|---|---|---|
| agg_weekly_token_transfer_metrics_* (6 siblings, direct) | LARGE | 7-week (49d) | ~$260 | 6 | $1,560 |
| agg_monthly_token_transfer_metrics_* (6 siblings, direct) | LARGE | 3-month (92d) | ~$260 | 6 | $1,560 |
| agg_daily_token_metrics_by_entity (A3, direct) | LARGE | 7-day | ~$65 | 1 | $65 |
| **Phase 1.9 + 1.10 total** | | | | **13** | **~$3,185/year** |

Subtotal rounded to **~$3,120/yr** for rollup cubes (approximation — exact arithmetic 12 × $260 = $3,120; entity cube adds $65) = **~$3,185/yr**, treated as ~$3,120 + $65 in the final envelope row below.

**Phase 2 incremental:**

| Cube | Warehouse | Daily credits | Yearly |
|---|---|---|---|
| agg_daily_token_supply (7d) | LARGE | 0.03 | $22 |
| agg_daily_token_fees (7d) | MEDIUM | 0.05 | $37 |
| EZ_* generator (materialized views) | MEDIUM | trivial | <$5 |
| **Phase 2 incremental** | | | **~$64/year** |

**Final cost envelope (A1–A3 ratified 2026-04-23; A4 revised + A5 ratified 2026-04-23 11:17 UTC):**

| Component | Yearly |
|---|---|
| Phase 1 daily cubes (7): main + address + 5 grain-gap (direct) | ~$455/yr |
| Phase 1.5 dim_metric_catalog | <$5/yr |
| Phase 1.7 parity tests (weekly Dagster, MEDIUM) | ~$90/yr |
| Phase 1.9 rollup cubes (12 weekly+monthly siblings, direct) | ~$3,120/yr |
| Phase 1.10 entity cube (direct) | ~$65/yr |
| Phase 1+1.9+1.10 steady-state subtotal | **~$3,735/yr** |
| Phase 2.2 supply cube | ~$22/yr |
| Phase 2.3 fees cube | ~$37/yr |
| Phase 2.5 EZ_* generator (materialized views) | <$5/yr |
| Phase 2 subtotal | **~$64/yr** |
| Phase 1 + Phase 2 steady-state total | **~$3,800/yr** |

**Cost starting higher, optimize later.** DIRECT-EVERYWHERE ships at ~$3,800/yr steady-state, ~10× the derived-path alternative ($371/yr). The derivation optimization lane is tracked at [#3916](https://github.com/Artemis-xyz/dbt/issues/3916) — once Phase 1 + Phase 2 are in production and empirical consumer query patterns + observed cost are available, evaluate whether to selectively derive grain-gap cubes from the address mart, rollup cubes' additive metrics from daily cubes (already implemented per §1.9 — so the derivation optimization would extend to distinct-count recompute on derived sources for non-entity rollups), and entity cube from a pre-aggregated upstream. Trigger conditions (per [#3916](https://github.com/Artemis-xyz/dbt/issues/3916)): cost drift > 30%, query latency > 10s on direct-path reads, or warehouse queue contention > 90-min daily build window.

**Full-refresh budget (one-off, guarded by `allow_full_refresh_*` vars):**

| Cube | 2XL credits | $ |
|---|---|---|
| agg_daily_token_transfer_metrics | 0.8–1.0 | $1.60–2.00 |
| agg_daily_token_address_metrics | 15–25 (upper est.) | $30–50 |
| agg_daily_token_supply | 0.5–0.8 | $1.00–1.60 |
| agg_daily_token_fees | 1.7–2.0 | $3.40–4.00 |

Address-grain full-refresh is the single biggest one-off cost. Slydell measures before first full-refresh; if >50 credits the policy becomes "incremental-only rebuilds, no FR without engineering approval."

## Rollback mechanisms

**Per-phase rollback plan. Rollback is always safer than a hot-patch.**

**Phase 1 rollback (any cube degrades):**
1. Flip `enabled=false` in the cube's config block. PR with a single-line diff. Merge + deploy.
2. Cube table persists in `CORE.METRICS` — consumers reading from it get stale-but-static data until disabled-cube warning lights up.
3. Root-cause in `CORE.METRICS_QUARANTINE` via `CREATE TABLE AS SELECT` — gives a snapshot to compare against.
4. Parity tests stay on `severity='warn'` — they surface the degradation without blocking other models.
5. Legacy cube not yet decommissioned, so consumers can re-point if needed.

**Staleness visibility on rollback (per Porter Stress Test 10, required companion to `enabled=false`):**
- **Stale-data flag on the cube row.** Rollback PR sets `is_backfill_in_progress=true` (or introduces an `is_rolled_back BOOLEAN` column if we want to disambiguate backfill from rollback semantically) via a one-row post-disable `UPDATE` or via a Dagster op. Consumer queries can filter `WHERE NOT is_rolled_back` to exclude stale rows once the column lands; until then, `is_backfill_in_progress` is the signal.
- **Disable the parity Dagster asset** for the cube (gate by cube `enabled` var or tag) to stop spurious parity failures every week against a stale nextgen side.
- **Notify downstream consumers** via `#data-platform` + `#data-alerts` Slack + a Notion status update + a stale-data sentinel view: `CREATE OR REPLACE VIEW CORE.METRICS.VW_<cube>_DISABLED AS SELECT 'DISABLED — see <notion-link>' AS status` to make staleness visible to BI tools that assume the cube is live.
- **Watermark staleness on re-enable:** `CORE.REGISTRY.metadata_recency` row persists through rollback. On re-enable, the first incremental sees a large gap in `synced_through_ts` → triggers detection backfill → may exceed the 10K contract safety cap. Re-enable runbook: (a) check registry watermark, (b) if gap >7 days, run `dbt run --full-refresh --vars '{"allow_full_refresh_<cube>=true"}'` on the cube, (c) confirm watermark advanced, (d) re-enable `enabled=true`, (e) schedule normal incremental.

**Detection-bridge rollback (§1.4):**
- Remove bridge pre-hook from affected cube; drop to manual `--full-refresh` via var.
- Delete `create_detected_stablecoin_bridge` macro once last consumer is gone.

**Parity-test rollback (§1.7):**
- Tests at `severity='warn'` don't block builds. Rollback = disable the Dagster asset.
- Cutover-gate snapshot (`nextgen_dbt/snapshots/metrics_cutover_audit.sql`) is append-only evidence; no rollback needed.

**Phase 2 rollback (supply or fees cube issue):**
- Same mechanism as Phase 1: flip `enabled=false`.
- Supply cube specifically: if the VW_ADDRESS_BALANCES_LABELED fix regresses, roll back 2.1 upstream via Samir. Cube auto-errors on compile, which fails the run — no bad data lands.

**Phase 2 EZ_* generator rollback:**
- Each generated view is independently rollback-able via `enabled=false` on its generator call. Ten entities = ten independent rollback units.

**Phase 3 rollback:** out of scope — Phase 3 is dependency-gated and not ratified yet.

## Gate conditions between phases

**Phase 1 → Phase 2:**
- All Phase 1 exit criteria green.
- 2 consecutive weeks of steady-state operation at ≤~5.5 credits/day (aligned with §Cost envelope DIRECT-EVERYWHERE target) OR within 30% relative drift of the plan estimate, flagged to Slydell above that threshold.
- Chris ratifies a "Phase 1 closed" note, filed in `planning/`.

**Phase 2 → Phase 3:**
- All Phase 2 exit criteria green.
- SCD2 `dim_addresses` production-ready (out-of-scope upstream signal).
- `dim_evm_sybil_addresses` cross-chain coverage ≥80%.

**Any-phase → rollback:** see §"Rollback mechanisms." Three consecutive days of cube failure triggers an automatic Phase 1-style disable; re-enablement requires Chris review.

## Open questions / known unknowns

Chris ratified the 7 big forks on 2026-04-22 (see synthesis §"Open questions — RATIFIED"). Remaining unknowns are implementation-level, not architectural:

1. **Address-grain cube full-refresh cost.** Peter estimates 15–25 credits; Slydell should measure before first FR run. If >50 credits, we restrict to incremental-only.
2. **Parity-test cadence economics.** Weekly = $460/yr; bi-weekly = $230/yr. Chris picks once Phase 1 is green.
3. **VW_ADDRESS_BALANCES_LABELED fix depth.** Phase 2.1 is scoped to "resolve the column anomaly." If Samir's root-cause reveals deeper pipeline issues, Phase 2.2 may slip — flagged.
4. **SVM-sibling mart scope.** Solana stablecoin coverage is out-of-scope for v1 but its parity tests sit in the same 26-chain test file tree. Some chains may stay yellow at Phase 1 close; acceptable per Chris ("stablecoin first is right").
5. **APY cube timing.** Out of scope for v1. Bolton §6c tracks it as a future follow-up. Not gating anything.

## Review-pass decision record (ratified by Chris 2026-04-23)

Four architectural decisions surfaced by the 5-lens scrutiny pass (2026-04-22). All four ratified by Chris 2026-04-23; summaries here for audit legibility.

### A1 — `artemis`-branch parity semantic (Bolton B1) — **RATIFIED 2026-04-23: Option B (deprecate)**

Legacy `stablecoin_metrics_artemis.sql:59-77` does a rank-1-per-tx collapse (keeps only the max-volume transfer per `tx_hash`, drops the rest). This is an MEV/router-fanout suppression. Nextgen cube applies no such collapse — `transfer_volume_usd = SUM(amount_usd)` over all transfers. Result: legacy's `artemis_stablecoin_transfer_volume` is systematically LOWER than the honest sum on any chain with multi-transfer txs (effectively all high-activity chains).

**Decision (Chris, 2026-04-23): Option B — deprecate the legacy rank-1-per-tx collapse.**

Nextgen `artemis_stablecoin_transfer_volume` is defined via a first-principles filter on the cube, with **no per-tx collapse**:

- **Exclude MEV:** `from_category_id != 'mev' AND to_category_id != 'mev'` (category-based to match the [PR #584](https://github.com/Artemis-xyz/dbt/pull/584) generalization away from app-based MEV flagging).
- **Exclude intra-CEX / intra-market-maker txs (two-sided check, per Bolton's revised analysis):** `NOT (from_sub_category_id IN ('cex','market_maker') AND to_sub_category_id IN ('cex','market_maker') AND from_application_id = to_application_id)`. Legacy uses a one-sided `from_sub_category` check (`stablecoin_metrics_artemis.sql:57`); Bolton flagged this as an undercount of inbound-only intra-CEX flows. Nextgen adopts the two-sided form.
- **No rank-1 collapse.** All remaining qualifying transfers aggregate honestly.

**Parity tolerance:** `artemis`-branch parity test tolerance widened to **30% relative** for the dual-run window — a loose safety net, not a convergence target. Nextgen is expected to exceed legacy (by the volume of non-max transfers per multi-transfer tx, plus any one-sided-vs-two-sided cex filter delta). The test exists to surface directional surprises (nextgen LOWER than legacy would be the alarming signal), not to enforce numeric parity.

**Option A preserved as future work:** if a downstream consumer surfaces a concrete need for the legacy semantic, implement as a semantic-layer derived metric on the labeled view. Tracked as [#3915 — investigate: preserve legacy artemis rank-1-per-tx-collapse as derivable semantic-layer metric](https://github.com/Artemis-xyz/dbt/issues/3915). Severity: LOW. No implementation work until a consumer need surfaces.

### A2 — `unique_senders` temporal-rollup gap (Bolton B2) — **RATIFIED 2026-04-23: Option B (preemptive cubes)**

Plan §1.3 solves spatial grain gaps (add a cube per consumer grain). Temporal rollups (weekly/monthly DAU) have the same structural bug: `SUM(unique_senders)` across days double-counts any sender active on multiple days. Correct weekly DAU requires `COUNT(DISTINCT from_address)` fresh on the labeled view; you can never SUM distinct-count columns across time.

**Decision (Chris, 2026-04-23): Option B — preemptive grain-gap + time-rollup cubes, with Bolton rollup-SQL discipline applied inside each cube.**

Concretely:

1. **Three new DAILY grain-gap cubes** added to Phase 1.3 (see §1.3 revised list):
   - `agg_daily_token_metrics_chain_transfer_type` at `(block_date, artemis_chain_id, labeled_transfer_type)`.
   - `agg_daily_token_metrics_symbol_transfer_type` at `(block_date, contract_address, token_symbol, labeled_transfer_type)` — `contract_address` in the grain disambiguates same-symbol-across-chains (e.g. USDT on ethereum vs USDT0 on tron).
   - `agg_daily_token_metrics_symbol` at `(block_date, contract_address, token_symbol)`.
   Each cube is correct-at-its-own-grain by construction. Cross-grain composition remains forbidden.

2. **Twelve new ROLLUP cubes** (see new §1.9) — weekly + monthly siblings for every daily cube except the address-grain cube (which does not weekly-roll cleanly):
   - Weekly: `agg_weekly_token_transfer_metrics`, `_chain_token`, `_chain`, `_chain_transfer_type`, `_symbol_transfer_type`, `_symbol` (6).
   - Monthly: `agg_monthly_token_transfer_metrics`, `_chain_token`, `_chain`, `_chain_transfer_type`, `_symbol_transfer_type`, `_symbol` (6).

3. **Bolton rollup-SQL discipline baked into §1.9:** additive metrics (`transfer_volume_usd/native`, `transfer_count`, `mint/burn/release/deposit_volume_usd/native`) SUM from the daily cube — cheap, MEDIUM warehouse. Distinct-count metrics (`unique_senders`, `unique_receivers`) recompute fresh via `COUNT(DISTINCT from_address)` / `COUNT(DISTINCT to_address)` against `vw_evm_token_transfers_labeled` filtered to `token_asset_class='stablecoin'` + the rollup grain — LARGE warehouse (EOA double-join cost). Never sum distinct-counts across time.

4. **Invariant test** added to §Parity testing Layer 1: for any rollup-cube DAU column, assert `SUM(daily_unique_senders)` over the rollup-grain partition **is greater than or equal to** the rollup cube's `unique_senders`. A violation means the rollup cube is summing from the daily cube instead of recomputing fresh (summing always overcounts, so `SUM >= fresh` is the load-bearing direction; if `SUM < fresh` we know the cube's output is wrong).

### A3 — EZ_* generator source table (Joanna B1) — **RATIFIED 2026-04-23: Option 1 (add entity-grain cube)** — **CLOSED 2026-04-25 via PR 1.10 (#3999)**

§2.5's generator materializes per-entity WIDE views from a LONG entity-grain source. None of the Phase 1 / Phase 2 contract-grain cubes carry an `artemis_protocol_id` column. Mapping `(contract_address, token_symbol) → artemis_protocol_id` is non-trivial at the application layer (one `tether` covers USDT + USDT0; USDC symbol maps to `circle` + `usdc`) — but `gold_protocol_contracts` already encodes this mapping natively via `(artemis_chain_id, contract_address) → artemis_protocol_id` (verified via Huntress), so no new seed is required.

**Decision (Chris, 2026-04-23): Option 1 — add `agg_daily_token_metrics_by_entity` as a Phase 1 cube (spec in new §1.10 below). The §2.5 EZ_* generator sources from this named cube. No `dim_entity_to_contracts` seed is needed — the join rides `gold_protocol_contracts` directly.**

**Closure (2026-04-25): PR 1.10 ships `agg_daily_token_metrics_by_entity` per §1.10 spec, with the §2.5 generator dependency now satisfied. Cube ships `enabled=false` per the standing-job-assignment discipline; an enable-PR follows once Chris ratifies for prod scheduling and the §2.5 generator is wired.**

Downstream consequence: §2.5's "LONG daily_entity_metrics source table" resolves to `CORE.METRICS.DAILY_TOKEN_METRICS_BY_ENTITY`. Generator scope for Phase 2 v1 is stablecoin entities only; equities-flavored `EQ_*` follow in a later phase once the equity-family cubes land.

### A4 — Chain-grain cube source — **REVISED 2026-04-23 11:17 UTC: Option 2 (DIRECT)** (superseding the 2026-04-23 initial ratification of Option 1 DERIVE)

§1.3 chain_token + chain + symbol + symbol_transfer_type + chain_transfer_type cubes read `vw_evm_token_transfers_labeled` DIRECTLY, NOT derived from `agg_daily_token_address_metrics`.

**Rev 1 (2026-04-23 morning, superseded):** Option 1 DERIVE — grain-gap cubes derive from the address-grain mart. MEDIUM warehouse, ~$1/yr per cube. Argument: cost optimization; Peter's compile-trace surfaced a `unique_receivers`-not-derivable blocker (address mart is one-sided per §1.2).

**Rev 2 (2026-04-23 11:17 UTC, ratified): Option 2 DIRECT** — every grain-gap cube reads labeled view directly. LARGE warehouse, ~$65/yr per cube. Chris's rationale: "Single-hop mental model + single-hop detection beats multi-hop cost optimization. OK with cost starting higher and optimizing later." Fresh-DAU at each grain via `COUNT(DISTINCT from_address)` and `COUNT(DISTINCT to_address)` on the labeled view resolves Peter's `unique_receivers` blocker (labeled view has both sender and receiver columns per transfer row, unlike the one-sided address mart). Direct path also makes the detection bridge's single-hop invariant hold uniformly across all cubes reading dim-labeled transfer data — no "this cube detects indirectly via the address cube's detection bridge."

**Concretely per grain-gap cube (post-revision):**
- **chain_token cube:** `GROUP BY (block_date, artemis_chain_id, contract_address, token_symbol, token_asset_class)` with `COUNT(DISTINCT from_address)` / `COUNT(DISTINCT to_address)` against `vw_evm_token_transfers_labeled WHERE token_asset_class='stablecoin'`. LARGE warehouse. ~40s per incremental. ~$65/yr.
- **chain cube:** `GROUP BY (block_date, artemis_chain_id, token_asset_class)` against same source. LARGE. ~40s. ~$65/yr.
- **chain_transfer_type cube:** `GROUP BY (block_date, artemis_chain_id, token_asset_class, labeled_transfer_type)` against same source. LARGE. ~40s. ~$65/yr.
- **symbol_transfer_type cube:** `GROUP BY (block_date, contract_address, token_symbol, token_asset_class, labeled_transfer_type)` against same source. LARGE. ~40s. ~$65/yr.
- **symbol cube:** `GROUP BY (block_date, contract_address, token_symbol, token_asset_class)` against same source. LARGE. ~40s. ~$65/yr.

**Follow-up derivation optimization:** tracked at [#3916](https://github.com/Artemis-xyz/dbt/issues/3916). Trigger condition: observed cost > 30% over plan OR consumer query latency > 10s OR warehouse queue contention > 90 min daily build window. Derivation restores the ~$1/yr-per-cube cost profile when demand justifies the engineering work.

Labeled-view reads are therefore REQUIRED for: main `agg_daily_token_transfer_metrics` (§1.1), `agg_daily_token_address_metrics` (§1.2), every grain-gap cube in §1.3 (post-revision), every rollup cube in §1.9 (per §A5), and the entity cube (§1.10). Single-hop across the board.

---

### A5 — Rollup + entity cube source (new) — **RATIFIED 2026-04-23 11:17 UTC: DIRECT (no derivation)**

Concurrent with A4 rev 2. Applies the same DIRECT-from-labeled-view principle to the rollup cube family (§1.9) and entity cube (§1.10).

**Context:** Slydell's EXPLAIN-based pressure test (2026-04-22) surfaced that the 12 weekly/monthly rollup cubes as originally costed were off by ~10–55× due to a missing warehouse-rate multiplier in §Cost envelope arithmetic AND the "49-day scan = 280 GB" estimate being ~2.2× wrong (actual EXPLAIN: 622 GB for 49-day). Slydell proposed Option 1 (derive rollup cubes from address mart, $12/yr total vs $3,108/yr direct). Chris chose DIRECT.

**Decision (Chris, 2026-04-23 11:17 UTC): DIRECT** — rollup cubes (§1.9) and entity cube (§1.10) read `vw_evm_token_transfers_labeled` directly for distinct-count recompute. Additive metrics in rollup cubes continue to SUM from the daily sibling cube (cheap, avoids re-scanning the labeled view for columns that roll trivially). Rationale identical to A4 rev 2: single-hop mental model + single-hop detection beats multi-hop cost optimization; OK with cost starting higher and optimizing later.

**Concretely:**
- Every rollup cube in §1.9 reads `vw_evm_token_transfers_labeled WHERE token_asset_class='stablecoin'` at its rollup window (7-week for weekly, 92-day for monthly) for distinct-count recompute. LARGE warehouse.
- Entity cube (§1.10) reads `vw_evm_token_transfers_labeled` JOIN `gold_protocol_contracts` directly. LARGE warehouse.
- Additive rollup metrics (`transfer_volume_*`, `transfer_count`, `mint/burn/release/deposit_volume_*`) continue to SUM from the daily cube — a cheap internal optimization that does NOT violate the single-hop principle because the daily cube's row content is itself derived from the same labeled-view scan (so a weekly additive sum from the daily cube is logically equivalent to a fresh scan at weekly grain, just pre-aggregated).

**Follow-up derivation optimization:** same tracking issue [#3916](https://github.com/Artemis-xyz/dbt/issues/3916). A5 is the rollup + entity leg of the same deferral.

---

## Known v1 gaps

v1 ships with explicit coverage holes. Flagging here so customer-facing decks don't surface these as bugs.

1. **Agnostic schema is v1; cheat filter is v1 scope.** The agnostic transfer-metrics family schemas carry `token_asset_class` as a dim column, but every cube is cheat-filtered to `'stablecoin'` at build time. Expanding to governance tokens / RWA / yield-bearing / etc. is a Phase 3+ operation documented in §"Expansion path." The cheat-filter-removal bridge macro does not exist yet — implemented when the first expansion lands. **Cap warning (per Porter Stress Test 8):** dropping the cheat filter detects ALL non-stablecoin contracts as "newly in-scope" — if `gold_protocol_contracts` has >10K non-stablecoin contracts with `asset_class IN (<newly in-scope list>)` (likely once governance + RWA + yield-bearing are added), detection hits the 10K safety cap and skips. The filter-drop rollout is therefore gated on a coordinated `--full-refresh --vars '{"allow_full_refresh_<cube>_metrics": true}'` on every affected cube with Chris sign-off, not just a bridge-driven incremental fold-in. Budget the Snowflake cost accordingly — a full Phase 1 mart refresh on 4XL is the baseline (cube full-refresh credits enumerated in §Cost envelope full-refresh budget).
2. **Supply + fees cubes are cheat-filtered to stablecoin for v1.** Per the agnostic-naming extension (Chris 2026-04-23), `agg_daily_token_supply` + `agg_daily_token_fees` follow the same cheat-filter + agnostic-schema pattern as the transfer family. Stablecoin-scoped semantics live at the catalog layer (`stablecoin_supply`, `stablecoin_tokenholder_count`, `stablecoin_fees`, etc.). Future asset-class expansion = drop the cheat filter + add new catalog rows; no new cubes required.
3. **APY cube.** Out of v1 scope. Bolton §6c tracks as a future follow-up. Not gating anything.
4. **AS_OF labeled views (Phase 3 dependency-gated on SCD2 `dim_addresses`).** Historical metrics read with today's labels — a rename of "AAVE" or "Polymarket" silently rewrites historical Ripple bi-weeklies. Workaround: caveat all historical numbers as "labels-as-of-today." Plan §3.1.
5. **Sybil-filtered DAA (Phase 3 dependency-gated on `dim_evm_sybil_addresses`).** DAA figures include bots. Workaround: raw DAA with docstring flag in catalog. Plan §3.2.
6. **Application-grain stablecoin supply.** Andrew's bi-weekly Ripple deck ("USDS used by Spark, Syrup, Justin Sun but not elsewhere") needs `(date, chain, application_id, contract, symbol)` grain. v1 serves this via thick-slice query on `vw_evm_address_balances_labeled` — works but slow. Cube candidate for post-v1 follow-up (Joanna I1).
7. **Chain-level DAA (all-txn, not stablecoin-only).** The "is chain X working" sector-page metric. v1 stablecoin-first scope excludes this; legacy `EZ_<chain>_METRICS` continues to serve it (Joanna I2).
8. **Non-EVM stablecoin taxonomy.** Solana / Aptos / Sui stablecoin coverage depends on SVM-sibling marts (PR #3725). Phase 1.7 parity tests will skip non-EVM chains with `enabled=false` where no nextgen target exists.
9. **`labeled_transfer_type` open-enum governance risk (Bolton I7).** The 11-value enum can grow without mart awareness. Phase 1.1 ships `accepted_values` test on the column enumerating all 11 known values; adding a 12th requires updating (a) metric filter lists, (b) `__stablecoin_metric_branches.md` doc blocks (lives under `nextgen_dbt/models/metrics/cubes/` — renamed during PR #3932 folder reorg from the earlier placeholder `__metric_branches.md` when the single-file stablecoin/ folder was flattened with asset-class filename prefixes), (c) the `accepted_values` test, (d) parity-test baselines. Metrics CLAUDE.md (Phase 2.4) documents the review checklist.
10. **Three overlapping transfer-type columns on the labeled view** (`transfer_category`, `transfer_classification`, `labeled_transfer_type`). Metric filters use `labeled_transfer_type`; legacy parity tests use `transfer_category`. Disambiguation is Phase 2.4 docs work (Bolton N1).
11. **Per-token fee attribution.** `agg_daily_token_fees` is chain-grain only. "What did USDT-on-Ethereum cost in gas?" requires a new cube with attribution policy (Joanna N4).
12. **Customer datashare path.** Legacy `AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN` is exposed via `ART_SHARE` to Tether-team + Cumberland. v1 doesn't extend the share to new cubes; cutover plan must address (Joanna N5).
13. **Receiver-grain (per-address) transfer metrics.** Surfaced by PR 1.2 (`agg_daily_token_address_metrics`): the cube is sender-grain-only by design (per plan §1.2 — receiver-side stats would roughly double row count). Questions like "top 20 USDC recipients this week" are not answerable from this cube alone. Workaround: thick-slice aggregation on `vw_evm_token_transfers_labeled` grouped by `to_address`. No inverse receiver-grain cube is in scope for v1; Phase 2+ candidate if demand surfaces.
14. **Balances / holdings at address grain.** Surfaced by PR 1.2: zero balance data in any Phase 1 cube. "Top 100 USDC holders today" = thick-slice on `vw_evm_address_balances_labeled` until a dedicated balance cube lands. Tied to #6 (application-grain supply) — both resolve when supply is cubed post-v1.

---

## References

**Source lens docs (the four perspectives):**
- `/Users/artemis/farm-artemis-data/lumbergh/planning/2026-04-22-metrics-mart-synthesis.md` — ratified synthesis (primary authority)
- `/Users/artemis/farm-artemis-data/peter/planning/2026-04-22-metrics-mart-dbt-design.md` — Peter, dbt model design
- `/Users/artemis/farm-artemis-data/bolton/planning/2026-04-22-nextgen-metrics-mart-semantic.md` — Bolton, metric semantics
- `/Users/artemis/farm-artemis-data/slydell/planning/2026-04-22-metrics-mart-cost-research.md` — Slydell, Snowflake cost/perf
- `/Users/artemis/farm-artemis-data/joanna/planning/2026-04-22-metrics-mart-consumer-lens.md` — Joanna, consumer lens

**Existing repository patterns (load-bearing):**
- `nextgen_dbt/models/core/evm/CLAUDE.md` — authoritative nextgen pattern reference
- `nextgen_dbt/models/core/evm/vw_evm_token_transfers_labeled.sql` — the "fat view" the thin mart reads from
- `nextgen_dbt/models/core/evm/vw_evm_address_balances_labeled.sql` — source for supply cube
- `nextgen_dbt/models/core/evm/vw_evm_transactions_labeled.sql` — source for fees cube
- `nextgen_dbt/models/metrics/cubes/agg_daily_token_transfer_metrics.sql` — existing scaffold (enabled=false) to be corrected in Phase 1.1
- `nextgen_dbt/models/metrics/breakdowns/vw_token_breakdown_{chain,symbol,category,application,transfer_type}.sql` — consumer-facing slice views (renamed stablecoin → token per Chris 2026-04-23)
- `nextgen_dbt/models/metrics/p2p/vw_p2p_transfer_metrics.sql` — p2p view, reference pattern
- `nextgen_dbt/models/dimensions/protocol_contracts/gold/gold_protocol_contracts.sql` — SCD2 dim source
- `nextgen_dbt/tests/core/evm/compare_{chain}_stablecoin_volume.sql` × 10 — parity test baseline to extend

**Ratified decision record (Chris, 2026-04-22):**
- Q1 (enabled=false origin): PR #3200, merged 2026-03-11 by chrisrogers37 — labeled-views gate lifted.
- Q2 (detection bridges): YES — mirror core/evm pattern.
- Q3 (warehouse MEDIUM→LARGE for stablecoin mart): YES.
- Q4 (backwards-compat aliases): NO — clean separate build.
- Q5 (address-grain in v1): YES.
- Q6 (unique_senders): (c) multiple thin cubes at consumer-meaningful grains.
- Q7 (phase sequence): stablecoin-first, three-phase as specified.

**Related in-flight / upstream:**
- SCD2 `dim_addresses` initiative (Chris, in flight) — Phase 3 dependency.
- Akhil's catalog YAML pattern — referenced for Phase 2.5.
- Slydell's EOA_ADDRESSES clustering investigation — future cost-reduction follow-up.

**Follow-up GitHub issues (Artemis-xyz/dbt):**
- [#3915](https://github.com/Artemis-xyz/dbt/issues/3915) — investigate: preserve legacy artemis rank-1-per-tx-collapse as derivable semantic-layer metric (A1 Option A preservation).
- [#3916](https://github.com/Artemis-xyz/dbt/issues/3916) — future derive-optimization for chain-grain + rollup + entity cubes (A4/A5 alternative path, deferred from DIRECT-EVERYWHERE v1 per Chris 2026-04-23 11:17 UTC). Trigger conditions: cost drift > 30%, query latency > 10s, or warehouse queue contention > 90-min daily build.
- [#3917](https://github.com/Artemis-xyz/dbt/issues/3917) — date-macro consolidation (3-mode dispatch: lookback / self-heal / explicit-range). Supersedes the Phase 1.0 `build_chain_date_range_pred_filter` interim macro introduced in §Rollout plan.

---

*End of plan. Once merged into `Artemis-xyz/dbt/documentation/plans/2026-04-22-metrics-mart-v1.md`, this is the durable artifact. Phase 1 PRs reference back to this file by path + commit SHA. Updates are new sections, not edits to prior sections — append-only for audit legibility.*
