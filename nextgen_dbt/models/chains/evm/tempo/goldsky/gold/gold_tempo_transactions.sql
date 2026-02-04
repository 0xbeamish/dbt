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
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TEMPO_SMALL', 'NEXTGEN_TEMPO_XL')],
    database="GOLD",
    schema="TEMPO"
) }}

-- Gold layer: Production-grade transactions (incremental, direct from Bronze)
-- Silver layer deprecated - all schema alignment done in Bronze
-- Business logic flags (is_gas_fee, is_native_transfer_from_tx) are added in unified layer
-- NOTE: Tempo is an L1 chain - l1_fee and l1_transaction_metadata are NULL


with bronze_transactions as (
    -- Reference: goldsky/bronze/bronze_tempo_transactions.sql
    select * from {{ ref("bronze_tempo_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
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
    transaction_index,  -- Standardized naming (from Bronze)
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
    fallback_price,  -- Null for Tempo (no genesis transactions)
    l1_fee,  -- NULL for L1 chains (Tempo is L1)
    l1_transaction_metadata,  -- NULL for L1 chains (Tempo is L1)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_transactions
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
