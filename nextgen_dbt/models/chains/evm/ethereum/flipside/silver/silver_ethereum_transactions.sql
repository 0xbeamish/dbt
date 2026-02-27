{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="SILVER",
    schema="ETHEREUM",
    group="ethereum"
) }}

-- Silver layer: ACTIVE for Ethereum transactions
-- Reason: Unions bronze_ethereum_transactions with bronze_ethereum_genesis_transactions
-- Genesis transactions are from 2015-07-29 (8,893 rows) and only included on full refresh
-- Genesis has 26 columns vs regular Bronze's 38 — missing columns are NULL-padded here


with bronze_transactions as (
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
        y_parity,
        access_list,
        r,
        s,
        v,
        source_unique_id,
        additional_chain_metadata,
        artemis_chain_id,
        chain,
        vm_type,
        source_system,
        ingested_at,
        updated_at,
        source_row_hash
    from {{ ref("bronze_ethereum_transactions") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

{% if not is_incremental() %}
bronze_genesis as (
    -- Genesis has 26 columns — NULL-pad the 12 missing fields for UNION alignment
    select
        block_number,
        block_timestamp,
        block_date,
        transaction_hash,
        from_address,
        to_address,
        null::varchar as origin_function_signature,
        value,
        value_precise_raw,
        value_precise,
        tx_fee,
        tx_fee_precise,
        tx_succeeded,
        null::number(38,0) as tx_type,
        nonce,
        transaction_index,
        null::varchar as input_data,
        gas_price,
        gas_price as effective_gas_price,  -- genesis: effective = gas_price (no EIP-1559)
        gas_used,
        gas_limit,
        null::number(38,0) as cumulative_gas_used,
        null::float as max_fee_per_gas,
        null::float as max_priority_fee_per_gas,
        null as y_parity,
        null::variant as access_list,
        null as r,
        null as s,
        null as v,
        source_unique_id,
        additional_chain_metadata,
        artemis_chain_id,
        chain,
        vm_type,
        source_system,
        ingested_at,
        updated_at,
        source_row_hash
    from {{ ref("bronze_ethereum_genesis_transactions") }}
),
{% endif %}

unified_txns as (
    select * from bronze_transactions
    {% if not is_incremental() %}
    union all
    select * from bronze_genesis
    {% endif %}
)

select *
from unified_txns
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
