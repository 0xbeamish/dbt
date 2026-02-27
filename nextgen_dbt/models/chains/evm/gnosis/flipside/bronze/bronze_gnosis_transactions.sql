{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_GNOSIS_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_GNOSIS_SMALL', 'NEXTGEN_GNOSIS_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="GNOSIS",
    enabled=false,
    group="gnosis"
) }}

-- Bronze layer: Provider normalization (Flipside) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Gnosis RAW does NOT have: R, S, V signature fields (only has Y_PARITY + ACCESS_LIST)
-- Gnosis RAW does NOT have: blob fields, authorization_list, L1 fields


with raw_transactions as (
    select * from {{ ref("raw_gnosis_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'gnosis'
        and is_current = true
)

select
    -- Core transaction fields
    block_number,
    block_timestamp,
    block_timestamp::date as block_date,  -- Computed: for clustering and optimized joins
    tx_hash as transaction_hash,  -- Standardized naming
    lower(from_address) as from_address,  -- Lowercase for consistency
    lower(to_address) as to_address,  -- Lowercase for consistency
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
    -- Gas fields (Flipside provides Gwei → convert to Wei)
    gas_price * 1e9 as gas_price,  -- Flipside Gwei → Wei conversion justified: standardize to Wei across all providers
    effective_gas_price * 1e9 as effective_gas_price,  -- Flipside Gwei → Wei conversion justified: standardize to Wei across all providers
    gas_used,
    gas_limit,
    cumulative_gas_used,
    max_fee_per_gas * 1e9 as max_fee_per_gas,  -- Flipside Gwei → Wei conversion justified: standardize to Wei across all providers
    max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,  -- Flipside Gwei → Wei conversion justified: standardize to Wei across all providers
    -- Signature fields (Gnosis only has y_parity + access_list, no R/S/V)
    y_parity,
    access_list,
    -- Source unique ID
    fact_transactions_id as source_unique_id,
    -- Chain-specific metadata (NULL for Gnosis — L1 with no chain-unique fields)
    null::variant as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for change detection (mutable content fields only)
    --
    -- EXCLUDED (immutable blockchain data):
    --   - block_number, block_timestamp, block_date
    --   - transaction_hash (unique key)
    --   - transaction_index, tx_succeeded, nonce, tx_type
    --   - origin_function_signature
    --
    -- EXCLUDED (metadata/tracking columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - value, value_precise (computed from value_precise_raw)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - from_address, to_address, value_precise_raw, input_data
    --   - gas_used, gas_limit, tx_fee, tx_fee_precise
    --   - gas_price, effective_gas_price, max_fee_per_gas, max_priority_fee_per_gas
    --   - access_list, y_parity
    --
    -- NOTE: Uses normalize_numeric_for_hash for FLOAT columns to prevent spurious hash changes
    md5(concat_ws('|',
        coalesce(lower(from_address), ''),
        coalesce(lower(to_address), ''),
        coalesce(value_precise_raw::varchar, ''),
        coalesce(input_data, ''),
        coalesce(gas_used::varchar, ''),
        coalesce(gas_limit::varchar, ''),
        {{ normalize_numeric_for_hash('tx_fee', precision=18) }},
        coalesce(tx_fee_precise::varchar, ''),
        {{ normalize_numeric_for_hash('gas_price', precision=9) }},
        {{ normalize_numeric_for_hash('effective_gas_price', precision=9) }},
        {{ normalize_numeric_for_hash('max_fee_per_gas', precision=9) }},
        {{ normalize_numeric_for_hash('max_priority_fee_per_gas', precision=9) }},
        coalesce(access_list::varchar, ''),
        coalesce(y_parity::varchar, '')
    )) as source_row_hash
from raw_transactions
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
