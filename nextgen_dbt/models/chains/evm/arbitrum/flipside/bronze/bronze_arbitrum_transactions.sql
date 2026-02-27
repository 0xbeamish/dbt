{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ARBITRUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_SMALL', 'NEXTGEN_ARBITRUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="ARBITRUM",
    group="arbitrum"
) }}

-- Bronze layer: Provider normalization (Flipside) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Arbitrum-specific: gas_price_bid → gas_price, gas_price_paid → effective_gas_price
-- Chain-unique fields (timeboosted, l1_block_number, l1_gas_used) → additional_chain_metadata
-- Arbitrum RAW does NOT have: blob fields, authorization_list, effective_gas_price, gas_price


with raw_transactions as (
    select * from {{ ref("raw_arbitrum_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'arbitrum'
        and is_current = true
)

select
    -- Core transaction fields
    block_number,
    block_timestamp,
    block_timestamp::date as block_date,  -- Computed: for clustering and optimized joins
    tx_hash as transaction_hash,  -- Standardized naming
    lower(from_address) as from_address,
    lower(to_address) as to_address,
    origin_function_signature,
    value,
    value_precise_raw,
    value_precise,
    tx_fee,
    tx_fee_precise,
    tx_succeeded,
    tx_type,
    nonce,
    tx_position as transaction_index,  -- Standardized naming
    input_data,
    -- Gas fields: Arbitrum uses gas_price_bid/gas_price_paid instead of gas_price/effective_gas_price
    -- Flipside provides Gwei → convert to Wei
    gas_price_bid * 1e9 as gas_price,
    gas_price_paid * 1e9 as effective_gas_price,
    gas_used,
    gas_limit,
    cumulative_gas_used,
    max_fee_per_gas * 1e9 as max_fee_per_gas,
    max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,
    -- Signature fields (real for Flipside)
    y_parity,
    access_list,
    r,
    s,
    v,
    -- Source unique ID
    fact_transactions_id as source_unique_id,
    -- Chain-specific metadata organized by domain:
    -- l1_settlement_data: L1 settlement reference data (informational — Arbitrum Nitro embeds L1 cost in tx_fee,
    --   so these are metadata fields, not a cost breakdown like OP Stack's l1_fee/l1_gas_price/l1_fee_scalar)
    -- chain_specific_fees: Chain-unique fee mechanics not in standard EVM gas model
    object_construct_keep_null(
        'l1_settlement_data', object_construct_keep_null(
            'l1_block_number', l1_block_number,  -- L1 block this tx's batch was posted to
            'l1_gas_used', gas_used_for_l1  -- Estimated L1 gas consumed by posting this tx's data
        ),
        'chain_specific_fees', object_construct_keep_null(
            'timeboosted', timeboosted  -- True if tx used Arbitrum express lane auction
        )
    ) as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for change detection (includes Arbitrum-specific fields)
    md5(concat_ws('|',
        coalesce(lower(from_address), ''),
        coalesce(lower(to_address), ''),
        coalesce(value_precise_raw::varchar, ''),
        coalesce(input_data, ''),
        coalesce(gas_used::varchar, ''),
        coalesce(gas_limit::varchar, ''),
        {{ normalize_numeric_for_hash('tx_fee', precision=18) }},
        coalesce(tx_fee_precise::varchar, ''),
        {{ normalize_numeric_for_hash('gas_price_bid', precision=9) }},
        {{ normalize_numeric_for_hash('gas_price_paid', precision=9) }},
        {{ normalize_numeric_for_hash('max_fee_per_gas', precision=9) }},
        {{ normalize_numeric_for_hash('max_priority_fee_per_gas', precision=9) }},
        coalesce(access_list::varchar, ''),
        coalesce(y_parity::varchar, ''),
        coalesce(timeboosted::varchar, ''),
        coalesce(l1_block_number::varchar, ''),
        coalesce(gas_used_for_l1::varchar, '')
    )) as source_row_hash
from raw_transactions
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
