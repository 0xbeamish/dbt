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
    snowflake_warehouse='NEXTGEN_ZKSYNC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ZKSYNC_SMALL', 'NEXTGEN_ZKSYNC_XL')],
    database="BRONZE",
    schema="ZKSYNC",
    group="zksync"
) }}

-- Bronze layer: Provider normalization (Dune) + address normalization + row hashing
-- ZkSync differences from Kaia:
--   - GAS_PRICE is NUMBER(19,0) (already in Wei), no hex conversion needed
--   - No value_binary — value is VARCHAR scientific notation, converted via try_to_double
--   - No gas_price_binary, fee_payer, chain_id
--   - ZkSync-specific: l1_batch_number, l1_batch_tx_index → additional_chain_metadata 'zk_rollup' domain


with raw_transactions as (
    select * from {{ ref("raw_zksync_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'zksync'
        and is_current = true
),

-- Precompute value conversion for Dune's scientific notation VALUE field.
-- ZkSync does NOT have value_binary like Kaia. Instead, VALUE is a VARCHAR containing
-- scientific notation (e.g., '1.5e+20'). Use try_to_double to parse it.
converted_values as (
    select
        *,
        try_to_double(value) as value_wei  -- NULL when value is NULL or unparseable
    from raw_transactions
)

select
    -- Core transaction fields
    rt.block_number::number(38,0) as block_number,
    convert_timezone('America/Los_Angeles', 'UTC', rt.block_time)::timestamp_ntz(9) as block_timestamp,
    rt.block_date::date as block_date,
    lower(rt.hash_hex)::varchar(16777216) as transaction_hash,
    lower(rt.from_hex)::varchar(16777216) as from_address,
    lower(rt.to_hex)::varchar(16777216) as to_address,
    case
        when length(rt.data_hex) >= 10 then substring(rt.data_hex, 1, 10)
        else null
    end::varchar(16777216) as origin_function_signature,
    -- Value conversions: ZkSync VALUE is scientific notation string (e.g., '1.5e+20')
    -- Parsed via try_to_double in converted_values CTE, then converted to native token units
    (coalesce(rt.value_wei, 0)::float / 1e18)::float as value,
    -- value_precise_raw: Wei as numeric string (matches Ethereum's format)
    coalesce(rt.value_wei::varchar, '0') as value_precise_raw,
    -- value_precise: Native token units as numeric string (human-readable)
    coalesce((rt.value_wei::float / 1e18)::varchar, '0') as value_precise,
    -- Transaction fee: gas_used * effective_gas_price (in Wei), converted to native token
    -- ZkSync gas_price is NUMBER(19,0) already in Wei — use directly as effective gas price
    (rt.gas_used * rt.gas_price / 1e18)::float as tx_fee,
    (rt.gas_used * rt.gas_price)::varchar(16777216) as tx_fee_precise,
    rt.success::boolean as tx_succeeded,
    -- tx_type: Normalize Dune's string-typed `type` field to EIP-2718 numeric envelope IDs.
    -- ZkSync uses standard EVM type names (no Klaytn-specific long names)
    -- EIP-2718 type IDs: 0=Legacy, 1=AccessList (EIP-2930), 2=DynamicFee (EIP-1559), 3=Blob (EIP-4844)
    case
        when rt.type = 'Legacy' then 0
        when rt.type = 'AccessList' then 1
        when rt.type = 'DynamicFee' then 2
        when rt.type = 'Blob' then 3
        else try_cast(rt.type as number)  -- handles numeric strings ('0', '1', etc.)
    end::number(38,0) as tx_type,
    rt.nonce::number(38,0) as nonce,
    rt.index::number(38,0) as transaction_index,
    rt.data_hex::varchar(16777216) as input_data,
    rt.gas_price::float as gas_price,
    -- In Dune, gas_price already IS the effective gas price (actual price paid per gas unit)
    rt.gas_price::float as effective_gas_price,
    rt.gas_used::number(38,0) as gas_used,
    rt.gas_limit::number(38,0) as gas_limit,
    sum(rt.gas_used) over (
        partition by rt.block_number
        order by rt.index
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    rt.max_fee_per_gas::float as max_fee_per_gas,
    rt.max_priority_fee_per_gas::float as max_priority_fee_per_gas,
    -- Access list (real data from Dune)
    rt.access_list::variant as access_list,
    -- Source unique ID
    rt.hash_hex::varchar(16777216) as source_unique_id,
    -- Chain-specific metadata packed into VARIANT by domain:
    -- zk_rollup: l1_batch_number, l1_batch_tx_index (ZkSync L1 settlement — not in standard schema)
    -- chain_specific_fees: priority_fee_per_gas (ZkSync EIP-1559 tip — not in standard schema)
    object_construct_keep_null(
        'zk_rollup', object_construct_keep_null(
            'l1_batch_number', rt.l1_batch_number,
            'l1_batch_tx_index', rt.l1_batch_tx_index
        ),
        'chain_specific_fees', object_construct_keep_null(
            'priority_fee_per_gas', rt.priority_fee_per_gas  -- Actual tip paid to validator (EIP-1559)
        )
    ) as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
    --
    -- EXCLUDED (immutable blockchain data - never changes once transaction is confirmed):
    --   - block_number, block_timestamp, block_date (immutable)
    --   - transaction_hash (unique key)
    --   - transaction_index (immutable - position in block)
    --   - tx_succeeded (immutable - transaction success status)
    --   - nonce (immutable - once transaction is confirmed, nonce is fixed)
    --   - tx_type (immutable - transaction type doesn't change once confirmed)
    --   - origin_function_signature (immutable - derived from input data)
    --
    -- EXCLUDED (metadata/tracking/computed columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - value, value_precise (computed/derived from value_precise_raw)
    --   - cumulative_gas_used (computed from gas_used using window function)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - from_address, to_address (transaction addresses - could be corrected if misidentified)
    --   - value (source of truth for value - could be corrected)
    --   - input_data (transaction input data - could be corrected if misidentified)
    --   - gas_used, gas_limit (gas calculations - could be corrected)
    --   - tx_fee, tx_fee_precise (fee calculations - could be corrected)
    --   - gas_price, effective_gas_price (gas pricing - could be corrected)
    --   - max_fee_per_gas, max_priority_fee_per_gas (EIP-1559 fee parameters - could be corrected)
    --   - access_list (EIP-2930 data - could be corrected)
    --   - l1_batch_number, l1_batch_tx_index (ZkSync-specific - could be corrected)
    md5(concat_ws('|',
        coalesce(lower(rt.from_hex), ''),
        coalesce(lower(rt.to_hex), ''),
        coalesce(rt.value::varchar, ''),
        coalesce(rt.data_hex, ''),
        coalesce(rt.gas_used::varchar, ''),
        coalesce(rt.gas_limit::varchar, ''),
        {{ normalize_numeric_for_hash('rt.gas_used * rt.gas_price / 1e18', precision=18) }},
        {{ normalize_numeric_for_hash('rt.gas_used * rt.gas_price', precision=0) }},
        {{ normalize_numeric_for_hash('rt.gas_price', precision=0) }},  -- gas_price
        {{ normalize_numeric_for_hash('rt.gas_price', precision=0) }},  -- effective_gas_price (= gas_price in Dune)
        {{ normalize_numeric_for_hash('rt.max_fee_per_gas', precision=0) }},
        {{ normalize_numeric_for_hash('rt.max_priority_fee_per_gas', precision=0) }},
        coalesce(rt.access_list::varchar, ''),
        coalesce(rt.l1_batch_number::varchar, ''),
        coalesce(rt.l1_batch_tx_index::varchar, ''),
        coalesce(rt.priority_fee_per_gas::varchar, '')
    )) as source_row_hash
from converted_values rt  -- aliased 'rt' to keep all existing column references unchanged
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
