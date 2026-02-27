{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_LINEA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_LINEA_SMALL', 'NEXTGEN_LINEA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="SILVER",
    schema="LINEA",
    group="linea"
) }}

-- Silver layer: ACTIVE for Linea transactions
-- Reason: Joins bronze_linea_transactions with bronze_linea_receipts
-- Goldsky delivers Linea receipt data in a separate parquet from transactions
-- This join enriches transactions with gas_used, effective_gas_price, receipt_contract_address
-- and enables tx_fee computation
--
-- Fields enriched from receipts:
--   - gas_used, effective_gas_price, receipt_contract_address (from bronze_linea_receipts)
--   - tx_fee, tx_fee_precise (computed from gas_used * effective_gas_price)
--
-- Fields NULL-padded (genuinely missing from Goldsky Linea pipeline):
--   - tx_succeeded (receipt_status not in either parquet)
--   - cumulative_gas_used (not in either parquet)


with bronze_transactions as (
    select * from {{ ref("bronze_linea_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

bronze_receipts as (
    -- No date filter: receipts have no timestamp, join full table
    -- LEFT JOIN ensures transactions without receipts are preserved (with NULLs)
    select * from {{ ref("bronze_linea_receipts") }}
)

select
    bt.block_number,
    bt.block_timestamp,
    bt.block_date,
    bt.transaction_hash,
    bt.from_address,
    bt.to_address,
    bt.origin_function_signature,
    bt.value,
    bt.value_precise_raw,
    bt.value_precise,
    -- tx_fee: Compute from receipt data (gas_used * effective_gas_price / 1e18)
    (br.gas_used * coalesce(br.effective_gas_price, bt.gas_price) / 1e18)::float as tx_fee,
    (br.gas_used * coalesce(br.effective_gas_price, bt.gas_price))::varchar(16777216) as tx_fee_precise,
    -- tx_succeeded: receipt_status not available from Goldsky Linea
    null::boolean as tx_succeeded,
    bt.tx_type,
    bt.nonce,
    bt.transaction_index,
    bt.input_data,
    bt.gas_price,
    -- effective_gas_price: Use receipt value when available, fall back to gas_price
    coalesce(br.effective_gas_price, bt.gas_price)::float as effective_gas_price,
    -- gas_used: From receipt data
    br.gas_used::number(38,0) as gas_used,
    bt.gas_limit,
    -- cumulative_gas_used: Not available from Goldsky Linea
    null::number(38,0) as cumulative_gas_used,
    bt.max_fee_per_gas,
    bt.max_priority_fee_per_gas,
    -- Receipt contract address from receipts
    br.receipt_contract_address,
    bt.source_unique_id,
    bt.additional_chain_metadata,
    -- Chain metadata (carried forward from Bronze)
    bt.artemis_chain_id,
    bt.chain,
    bt.vm_type,
    bt.source_system,
    bt.ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Recompute to include receipt data for change detection
    -- This allows Gold to detect when receipt data is added/changed for a transaction
    md5(concat_ws('|',
        coalesce(bt.from_address, ''),
        coalesce(bt.to_address, ''),
        coalesce(bt.value_precise_raw, ''),
        coalesce(bt.input_data, ''),
        coalesce(br.gas_used::varchar, ''),
        coalesce(bt.gas_limit::varchar, ''),
        {{ normalize_numeric_for_hash('br.gas_used * coalesce(br.effective_gas_price, bt.gas_price) / 1e18', precision=18) }},
        coalesce((br.gas_used * coalesce(br.effective_gas_price, bt.gas_price))::varchar, ''),
        coalesce(bt.gas_price::varchar, ''),
        coalesce(coalesce(br.effective_gas_price, bt.gas_price)::varchar, ''),
        coalesce(bt.max_fee_per_gas::varchar, ''),
        coalesce(bt.max_priority_fee_per_gas::varchar, ''),
        coalesce(br.receipt_contract_address, '')
    )) as source_row_hash
from bronze_transactions bt
left join bronze_receipts br
    on bt.transaction_hash = br.transaction_hash
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
