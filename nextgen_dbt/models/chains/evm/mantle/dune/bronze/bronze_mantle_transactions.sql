{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MANTLE_SMALL', 'NEXTGEN_MANTLE_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="MANTLE",
    group="mantle"
) }}

-- Bronze layer: Provider normalization (Dune) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
--
-- PRECISION: Dune provides VALUE_BINARY and GAS_PRICE_BINARY as 64-char zero-padded
-- hex strings (uint256). Bronze converts to NUMBER(38,0) via try_to_number with hex
-- format pattern — NO FLOAT SHORTCUT. Matches dispatch hard rule.
-- (Snowflake's hex format string 'XXX...' is capped at 38 characters; ltrim leading zeros
-- to keep length under 38. Safe for all real-world values; overflow only at ~3.4e27 MNT.)
--
-- MANTLE-SPECIFIC (OP-Stack L2):
--   - Packs L1 fee fields (l1_fee, l1_gas_used, l1_gas_price, l1_fee_scalar, l1_block_number,
--     l1_timestamp, l1_tx_origin) into additional_chain_metadata.l1_settlement_data
--   - Effective tx fee includes L1 settlement: (gas_used * gas_price + l1_fee) / 1e18
--   - System transactions (from 0xdeaddead...0001, type='126') have null chain_id;
--     we rely on the 'mantle' literal from gold_chains_metadata instead.

with raw_transactions as (
    select * from {{ ref("raw_mantle_transactions") }}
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
    where chain = 'mantle'
        and is_current = true
),

-- Precompute hex→number conversions for Dune's *_binary fields.
-- try_to_number('0x' || hex_string, 16) DOES NOT work in Snowflake: 16 is PRECISION, not base.
-- Correct pattern: try_to_number(ltrim(hex, '0'), repeat('X', len)).
converted_values as (
    select
        *,
        try_to_number(
            nullif(ltrim(nullif(trim(value_binary), ''), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(nullif(trim(value_binary), ''), '0'), '')), 1))
        ) as value_wei,
        try_to_number(
            nullif(ltrim(nullif(trim(gas_price_binary), ''), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(nullif(trim(gas_price_binary), ''), '0'), '')), 1))
        ) as gas_price_wei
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
    -- Value: NUMBER(38,0) wei → native MNT (float for display only)
    (coalesce(rt.value_wei, 0)::float / 1e18)::float as value,
    coalesce(rt.value_wei::varchar, '0') as value_precise_raw,  -- Wei as numeric string (precision source of truth)
    -- Use NUMBER(38,18) division to avoid FLOAT round-trip precision loss.
    coalesce((rt.value_wei::decimal(38,0) / pow(10, 18))::decimal(38,18)::varchar, '0') as value_precise,
    -- Transaction fee (OP-Stack): (gas_used * gas_price + l1_fee) / 1e18
    -- gas_price_wei is effective gas price (Dune provides post-EIP-1559 effective value directly).
    ((rt.gas_used * coalesce(rt.gas_price_wei, 0) + coalesce(rt.l1_fee, 0)) / 1e18)::float as tx_fee,
    (rt.gas_used * coalesce(rt.gas_price_wei, 0) + coalesce(rt.l1_fee, 0))::varchar(16777216) as tx_fee_precise,
    rt.success::boolean as tx_succeeded,
    -- tx_type: Normalize Dune's string-typed `type` field to EIP-2718 numeric envelope IDs.
    -- Mantle system transactions use type '126' (0x7e) — OP-Stack deposit transactions. Map to 126.
    case
        when rt.type = 'Legacy' or rt.type = '0' then 0
        when rt.type = 'AccessList' or rt.type = '1' then 1
        when rt.type = 'DynamicFee' or rt.type = '2' then 2
        when rt.type = 'Blob' or rt.type = '3' then 3
        else try_cast(rt.type as number)  -- handles numeric strings ('126' for OP-Stack system txns)
    end::number(38,0) as tx_type,
    rt.nonce::number(38,0) as nonce,
    rt.index::number(38,0) as transaction_index,
    rt.data_hex::varchar(16777216) as input_data,
    rt.gas_price_wei::float as gas_price,
    rt.gas_price_wei::float as effective_gas_price,  -- Dune gas_price IS effective
    rt.gas_used::number(38,0) as gas_used,
    rt.gas_limit::number(38,0) as gas_limit,
    sum(rt.gas_used) over (
        partition by rt.block_number
        order by rt.index
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    rt.max_fee_per_gas::float as max_fee_per_gas,
    rt.max_priority_fee_per_gas::float as max_priority_fee_per_gas,
    rt.access_list::variant as access_list,
    lower(rt.hash_hex)::varchar(16777216) as source_unique_id,
    -- Chain-specific metadata: OP-Stack L1 settlement fields + priority_fee_per_gas
    object_construct_keep_null(
        'l1_settlement_data', object_construct_keep_null(
            'l1_fee', rt.l1_fee,
            'l1_gas_used', rt.l1_gas_used,
            'l1_gas_price', rt.l1_gas_price,
            'l1_fee_scalar', rt.l1_fee_scalar,
            'l1_block_number', rt.l1_block_number,
            'l1_timestamp', rt.l1_timestamp,
            'l1_tx_origin', lower(rt.l1_tx_origin_hex)
        ),
        'chain_specific_fees', object_construct_keep_null(
            'priority_fee_per_gas', rt.priority_fee_per_gas
        )
    ) as additional_chain_metadata,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash — INCLUDES mutable/correctable fields, EXCLUDES immutable keys and metadata.
    md5(concat_ws('|',
        coalesce(lower(rt.from_hex), ''),
        coalesce(lower(rt.to_hex), ''),
        coalesce(rt.value_binary::varchar, ''),
        coalesce(rt.data_hex, ''),
        coalesce(rt.gas_used::varchar, ''),
        coalesce(rt.gas_limit::varchar, ''),
        {{ normalize_numeric_for_hash('(rt.gas_used * coalesce(rt.gas_price_wei, 0) + coalesce(rt.l1_fee, 0)) / 1e18', precision=18) }},
        {{ normalize_numeric_for_hash('rt.gas_used * coalesce(rt.gas_price_wei, 0) + coalesce(rt.l1_fee, 0)', precision=0) }},
        coalesce(rt.gas_price_binary::varchar, ''),
        {{ normalize_numeric_for_hash('rt.max_fee_per_gas', precision=0) }},
        {{ normalize_numeric_for_hash('rt.max_priority_fee_per_gas', precision=0) }},
        coalesce(rt.access_list::varchar, ''),
        coalesce(rt.priority_fee_per_gas::varchar, ''),
        coalesce(rt.l1_fee::varchar, ''),
        coalesce(rt.l1_gas_used::varchar, ''),
        coalesce(rt.l1_gas_price::varchar, ''),
        {{ normalize_numeric_for_hash('rt.l1_fee_scalar') }},
        coalesce(lower(rt.l1_tx_origin_hex), '')
    )) as source_row_hash
from converted_values rt
cross join chain_assignment c
