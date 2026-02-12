{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CELO_SMALL', 'NEXTGEN_CELO_XL')],
    database="SILVER",
    schema="CELO"
) }}

-- Silver layer: ACTIVE for Celo transactions (exception to optimization pattern)
-- Reason: Unions bronze_celo_transactions with bronze_celo_l1_transactions
-- L1 transactions are historical (blocks < 31,056,500) with corrected gas_price/fee_currency
-- On full refresh: exclude pre-31M blocks from main source + substitute L1 backup
-- On incremental: only main source runs (no new data below 31M)
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md


with bronze_transactions as (
    select * from {{ ref("bronze_celo_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    {% if not is_incremental() %}
        and block_number >= 31056500
    {% endif %}
),

{% if not is_incremental() %}
bronze_l1_transactions as (
    select * from {{ ref("bronze_celo_l1_transactions") }}
),
{% endif %}

unified_txns as (
    select * from bronze_transactions
    {% if not is_incremental() %}
    union all
    select * from bronze_l1_transactions
    {% endif %}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    from_address,
    to_address,
    origin_function_signature,
    value,
    value_precise_raw,
    value_precise,
    tx_fee,
    tx_fee_precise,
    tx_succeeded,
    tx_type,
    nonce,
    transaction_index,
    input_data,
    gas_price,
    effective_gas_price,
    gas_used,
    gas_limit,
    cumulative_gas_used,
    max_fee_per_gas,
    max_priority_fee_per_gas,
    blob_versioned_hashes,
    max_fee_per_blob_gas,
    blob_gas_used,
    blob_gas_price,
    y_parity,
    access_list,
    authorization_list,
    r,
    s,
    v,
    fallback_price,
    l1_fee,
    l1_transaction_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from unified_txns
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
