{% docs per_vm_cubes_design %}
# Per-VM Stablecoin Token-Transfer Cubes

## Pattern

One cube per VM family writes to its own table in `CORE.METRICS`:

| VM      | Cube model                                  | Output table                                          |
|---------|---------------------------------------------|-------------------------------------------------------|
| EVM     | agg_daily_evm_token_transfer_metrics            | CORE.METRICS.daily_token_transfer_metrics             |
| SVM     | agg_daily_svm_token_transfer_metrics        | CORE.METRICS.daily_svm_token_transfer_metrics         |
| MoveVM  | agg_daily_movevm_token_transfer_metrics     | CORE.METRICS.daily_movevm_token_transfer_metrics      |
| NearVM  | agg_daily_nearvm_token_transfer_metrics     | CORE.METRICS.daily_nearvm_token_transfer_metrics      |
| TVM     | agg_daily_tvm_token_transfer_metrics        | CORE.METRICS.daily_tvm_token_transfer_metrics         |
| XRPL    | agg_daily_xrpl_token_transfer_metrics       | CORE.METRICS.daily_xrpl_token_transfer_metrics        |
| Stellar | agg_daily_stellar_token_transfer_metrics    | CORE.METRICS.daily_stellar_token_transfer_metrics     |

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
2. Output alias: daily_VM_token_transfer_metrics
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
        SELECT TABLE_NAME, COLUMN_NAME, DATA_TYPE
        FROM CORE.INFORMATION_SCHEMA.COLUMNS
        WHERE TABLE_SCHEMA = 'METRICS'
          AND TABLE_NAME LIKE 'DAILY_%TOKEN_TRANSFER_METRICS'
    )
    SELECT COLUMN_NAME, DATA_TYPE, COUNT(*) AS tables_with_column
    FROM all_cube_columns
    GROUP BY 1, 2
    HAVING COUNT(*) != 7
    ORDER BY tables_with_column;

Zero rows = full parity. Any rows = column drift to investigate.
{% enddocs %}
