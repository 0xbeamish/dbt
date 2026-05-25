{% docs per_vm_cubes_design %}
# Per-VM Stablecoin Token-Transfer Cubes

## Pattern

One cube per VM family writes to its own per-VM schema in the `METRICS` database (post-#4674 graduation — table-name infix dropped, VM lifted into the schema):

| VM      | Cube model                                                      | Output table                                                                  |
|---------|-----------------------------------------------------------------|-------------------------------------------------------------------------------|
| EVM     | agg_daily_evm_transfer_metrics_chain_contract_transfer_type     | METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type               |
| SVM     | agg_daily_svm_token_transfer_metrics                            | METRICS.SVM.daily_token_transfer_metrics                                      |
| MoveVM  | agg_daily_movevm_token_transfer_metrics                         | METRICS.MOVEVM.daily_token_transfer_metrics                                   |
| NearVM  | agg_daily_nearvm_token_transfer_metrics                         | METRICS.NEARVM.daily_token_transfer_metrics                                   |
| TVM     | agg_daily_tvm_token_transfer_metrics                            | METRICS.TVM.daily_token_transfer_metrics                                      |
| XRPL    | agg_daily_xrpl_token_transfer_metrics                           | METRICS.XRPL.daily_token_transfer_metrics                                     |
| Stellar | agg_daily_stellar_token_transfer_metrics                        | METRICS.STELLAR.daily_token_transfer_metrics                                  |

(The EVM cube renamed in #5066 to the post-locked-convention alias; per-VM cubes keep the original `daily_token_transfer_metrics` alias pending their own per-VM rename refactor.)

## Column-shape parity

All cubes emit the same column set:

block_date, artemis_chain_id, chain, contract_address, token_symbol, token_asset_class, labeled_transfer_type,
transfer_volume_usd, transfer_volume_native, transfer_count, unique_transactions, unique_senders, unique_receivers,
mint_volume_usd, mint_volume_native, burn_volume_usd, burn_volume_native,
release_volume_usd, release_volume_native, deposit_volume_usd, deposit_volume_native,
metric_hash, value_hash, computed_at, data_through_date, last_loaded_at, is_backfill_in_progress

Column values can vary per-VM (e.g., release/deposit are 0 on VMs without treasury/bridge protocol_contracts classification today). Column shape and names are identical so downstream consumers can UNION ALL across cubes without column wrangling.

## Per-VM diffs from the EVM cube

Each per-VM cube is a copy of agg_daily_evm_token_transfer_metrics with these surgical changes:

1. Source view: per-VM labeled view (vw_svm_*, vw_movevm_*, etc.) instead of vw_evm_token_transfers_labeled
2. Output alias: daily_token_transfer_metrics (VM lives in the schema name, not the alias — post-#4674)
3. Detection bridge table name: _sc_VM_detected_contracts (per-VM scoping prevents session-temp collisions)
4. Recency consumer model name: VM_token_transfer_metrics
5. Warehouse prehook: per-VM warehouse pool (NEXTGEN_SOLANA_* for SVM, NEXTGEN_EVM_* for EVM, etc.)
6. Snowflake warehouse default: per-VM VM_LARGE
7. Tags: include the VM name for selectability
8. Release/deposit volumes: hardcoded to 0::float for VMs without treasury/bridge classification (SVM, currently); wire to actual flags once protocol_contracts gains those rows for that VM
9. metric_hash address case: drop lower() on contract_address for case-sensitive address chains (SVM Base58, XRPL Base58, Stellar Base32, TON Base64-url). EVM lower() is safe because EVM addresses normalize to hex-lowercase.

## Upstream prerequisites per VM

Each cube needs a labeled view (vw_VM_token_transfers_labeled) plus the underlying enriched view. Status today on main:

| VM      | Labeled view? | Enriched view? | _all/fact_VM_* rollup?               | Cube buildable today? |
|---------|--------------|----------------|--------------------------------------|-----------------------|
| EVM     | yes          | yes            | yes                                  | yes (already shipped) |
| SVM     | yes          | yes            | yes                                  | yes (this PR)         |
| MoveVM  | no           | no             | partial (in akhil/nextgen-aptos + akhil/nextgen-sui PRs) | After PRs land |
| NearVM  | no           | no             | partial (in akhil/nextgen-near PR)   | After PR lands        |
| TVM     | no           | no             | partial (in akhil/nextgen-ton PR)    | After PR lands        |
| XRPL    | no           | no             | partial (in akhil/nextgen-ripple PR) | After PR lands        |
| Stellar | no           | no             | partial (in akhil/nextgen-stellar PR)| After PR lands        |

For the 5 non-SVM/non-EVM VMs, building the cube also requires building vw_VM_token_transfers_enriched (joins per-VM unified token_transfers + price feed + protocol_contracts) and vw_VM_token_transfers_labeled (adds address labels). Each is a thin model (~80 lines) following the EVM/SVM precedent.

## Rollout sequence

1. Land SVM cube in this PR (proves the per-VM template works against existing infrastructure)
2. As each chain PR (mantle, katana, aptos, sui, near, ton, ripple, stellar) lands on main, add:
   - vw_VM_token_transfers_enriched.sql
   - vw_VM_token_transfers_labeled.sql
   - agg_daily_VM_token_transfer_metrics.sql
3. Each per-VM cube deploys as a stand-alone incremental table; no cross-cube dependencies.
4. Consumers (ez_metrics, dashboards) UNION across cubes when cross-VM aggregation is needed.

## Schema parity check

After all 7 cubes ship, validate parity with:

    WITH all_cube_columns AS (
        SELECT TABLE_SCHEMA, TABLE_NAME, COLUMN_NAME, DATA_TYPE
        FROM METRICS.INFORMATION_SCHEMA.COLUMNS
        WHERE TABLE_NAME = 'DAILY_TOKEN_TRANSFER_METRICS'
          AND TABLE_SCHEMA IN ('EVM', 'SVM', 'MOVEVM', 'NEARVM', 'TVM', 'XRPL', 'STELLAR')
    )
    SELECT COLUMN_NAME, DATA_TYPE, COUNT(*) AS schemas_with_column
    FROM all_cube_columns
    GROUP BY 1, 2
    HAVING COUNT(*) != 7
    ORDER BY schemas_with_column;

Zero rows = full parity. Any rows = column drift to investigate.

---

# Chain-rollup cube sub-pattern (NEW)

Per-VM token-transfer cubes (above) produce one row per
(block_date, chain, contract, symbol, transfer_type) — the right grain when
the consumer cares about per-contract / per-token stablecoin flows.

A **chain-rollup cube** produces ONE row per (block_date, chain) — the right
grain when the consumer cares about chain-level liveness: DAU, transaction
counts, fees, ledger close cadence, active Soroban-style smart-contract count.
This is what the legacy `ez_<chain>_metrics` family in the root project
produces, and it's what `bam_models/all_chains_gas_dau_txns_by_chain` consumes
to render cross-chain leaderboards.

**Shape: one cross-chain cube, multi-chain UNION ALL** (mirrors the EVM
token-transfer cube pattern). Per-chain CTEs handle chain-specific source
queries and address-case normalization, then UNION ALL into a unified
output. Non-applicable columns (e.g., `soroban_txns` for EVM legs) emit NULL.

Decision: Q3 2026-05-18 — chose cross-chain cube over per-chain cubes (the
alternative of one cube per chain was rejected). Per-VM token-transfer
cubes stay per-VM because their column shape varies per VM-property
(release/deposit volumes hardcoded 0 for chains without treasury classification,
metric_hash includes token_symbol on case-sensitive chains, etc.). The
chain-rollup cube's column shape is uniform across chains modulo NULL
columns, so unification at the cube layer is cheap.

## Pattern

| Cube model                  | Output table                          | Legs (UNION ALL)                            |
|-----------------------------|---------------------------------------|---------------------------------------------|
| agg_daily_chain_metrics     | METRICS.SHARED.daily_chain_metrics    | Stellar today; other chains plug in via additional CTEs |

Stellar is the first leg in this cube. Subsequent chains add a per-chain CTE
that produces the same column set; non-applicable columns (chain-specific
metrics like `soroban_txns`, `operations`, `active_contracts`) emit NULL on
legs where they don't apply.

## Column-shape (minimal native-from-facts contract)

A chain-rollup cube emits the columns it can compute natively from the
chain's `_all/fact_*` views; **deferred** columns (rolling-window DAU/WAU/MAU,
USD-priced fees, supply, TVL, market data) are explicitly listed in the cube's
docstring and either folded into a follow-up cube or assembled by the
downstream consumer (slice 6's `bam_models/all_chains_*` rewrite).

Stellar v1 columns:

| Column            | Type     | Source                                            |
|-------------------|----------|---------------------------------------------------|
| block_date        | date     | grain key                                         |
| chain             | varchar  | grain key (slug — canonical filter column)        |
| artemis_chain_id  | varchar  | `silver_chains_metadata` hash; immutable FK       |
| dau               | number   | COUNT(DISTINCT from_address) over fact_operations |
| txns              | number   | total transactions                                |
| classic_txns      | number   | non-Soroban transactions                          |
| soroban_txns      | number   | Soroban transactions (is_soroban=true)            |
| fees_native       | float    | SUM(fee_charged + COALESCE(resource_fee, 0))      |
| operations        | number   | typed operation count                             |
| ledgers_closed    | number   | block/ledger close count                          |
| active_contracts  | number   | distinct smart-contract IDs invoked               |
| metric_hash       | varchar  | MD5(block_date, chain, artemis_chain_id)          |
| value_hash        | varchar  | MD5 over numeric columns                          |
| computed_at       | tsntz    | run timestamp                                     |
| data_through_date | date     | = block_date                                      |
| last_loaded_at    | tsntz    | run timestamp                                     |
| is_backfill_in_progress | bool | flags.FULL_REFRESH                             |

Future chains may not have all of these. EVM-style chains have no `operations`
(transactions ARE the operations) and no `active_contracts` distinct from
transactions; substitute appropriate native columns and document the diff.
Chains without a Soroban-equivalent smart-contract layer drop `soroban_txns`
+ `active_contracts`. Schema parity is per-chain-rollup-cube, not
cross-chain-rollup-cube — that's the trade-off of the rollup grain.

## Adding a new chain to the cube

Each chain plugs in as a new CTE block in `agg_daily_chain_metrics.sql`:

1. **Per-chain source CTEs** — read whatever facts the chain ships
   (`gold_<chain>_transactions`, `gold_<chain>_operations` if applicable,
   `gold_<chain>_blocks` / `_ledgers`, etc.). Scope to the lookback window
   via `build_date_cte_filter` + `build_chain_in_clause` for the standard
   incremental + backfill behavior.
2. **Per-chain aggregation CTE** — produce one row per (block_date, chain,
   artemis_chain_id) with the chain's native metrics, COALESCEing missing
   joins to 0.
3. **Add the CTE to the `unified` UNION ALL** at the bottom of the file.
4. **Address case** — handle the chain's address case in its CTE before
   the UNION (no LOWER on Stellar Base32 / XRPL Base58 / SVM Base58 /
   TON Base64-url; LOWER safe on EVM hex-lowercase).
5. **Column shape** — every leg emits the full column set; non-applicable
   columns emit NULL (e.g., `soroban_txns` is NULL on EVM legs;
   `active_contracts` is NULL on chains without smart-contract events).
6. **Warehouse prehook** — kept at the cube level; bumps to the largest
   leg's warehouse pool as chains are added.

## Predicate + scoping

Use `build_chain_date_pred_filter` (not the stablecoin-detection variant) —
no per-contract detection bridge is needed at the chain-rollup grain.
`only_run_chains` / `fully_backfill_chains` work as documented for any
chain-scoped cube.

## Schema-parity check (chain-rollup family)

When ≥2 chain-rollup cubes have shipped, validate within-chain-rollup-cube
schema parity (cross-cube parity is NOT a goal — different chains expose
different native columns):

    WITH stellar_columns AS (
        SELECT COLUMN_NAME, DATA_TYPE
        FROM CORE.INFORMATION_SCHEMA.COLUMNS
        WHERE TABLE_SCHEMA = 'METRICS'
          AND TABLE_NAME = 'DAILY_STELLAR_CHAIN_METRICS'
    )
    -- compare each chain's column set against its own contract in
    -- nextgen_dbt/models/metrics/cubes/schema.yml; cross-chain UNION ALL
    -- consumers should select the intersection (block_date, chain,
    -- artemis_chain_id, dau, txns, fees_native) and document any
    -- chain-specific columns separately.

## Consumer pattern (slice 6+)

`bam_models/all_chains_*` UNIONs chain-rollup cubes for cross-chain rendering.
Required intersection across all chains: (block_date, chain, dau, txns, fees_*).
Per-chain optional columns (Soroban split, ledger close cadence,
active_contracts) are surfaced via per-chain views or follow-up cubes — not
shoehorned into the cross-chain leaderboard.
{% enddocs %}
