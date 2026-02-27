{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_genesis_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="ETHEREUM",
    group="ethereum"
) }}

-- Bronze layer: Genesis transactions for Ethereum (July 29, 2015)
-- Initial ETH allocations on launch day (8,893 rows from block 0)
-- Normalizes RAW genesis source without NULL-padding — only outputs columns that exist in RAW
-- Silver layer (silver_ethereum_transactions) handles UNION with bronze_ethereum_transactions
-- and NULL-pads missing columns for schema alignment
--
-- RAW source columns (11): block_number, block_timestamp, from_address, to_address,
--   value, gas_limit, gas_price, gas_used, nonce, transaction_index, tx_hash


with raw_genesis as (
    select * from {{ ref("raw_ethereum_genesis_transactions") }}
    -- Genesis transactions are static (single date: 2015-07-29)
    -- Only need to filter on first run or if source changes
    {% if is_incremental() %}
        where tx_hash not in (select transaction_hash from {{ this }})  -- RAW uses tx_hash, target uses transaction_hash
    {% endif %}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum'
        and is_current = true
)

select
    -- Core transaction fields (from RAW source)
    rt.block_number::number(38,0) as block_number,
    rt.block_timestamp::timestamp_ntz as block_timestamp,
    rt.block_timestamp::date as block_date,
    lower(rt.tx_hash)::varchar(16777216) as transaction_hash,
    lower(rt.from_address)::varchar(16777216) as from_address,
    lower(rt.to_address)::varchar(16777216) as to_address,
    -- Value conversions: RAW value is in Wei (integer), convert to ETH
    -- Genesis allocations range from small (1 ETH) to large (12M ETH for the crowdsale)
    (rt.value::float / 1e18)::float as value,
    coalesce(rt.value::varchar, '0') as value_precise_raw,
    coalesce((rt.value::float / 1e18)::varchar, '0') as value_precise,
    -- Transaction fee: gas_used * gas_price (genesis gas_price = 0, so tx_fee = 0)
    (rt.gas_used * rt.gas_price / 1e18)::float as tx_fee,
    (rt.gas_used * rt.gas_price)::varchar(16777216) as tx_fee_precise,
    true as tx_succeeded,  -- All genesis allocations succeeded
    rt.nonce::number(38,0) as nonce,
    rt.transaction_index::number(38,0) as transaction_index,
    -- Gas fields (already in Wei, no conversion needed)
    rt.gas_price::float as gas_price,
    rt.gas_used::number(38,0) as gas_used,
    rt.gas_limit::number(38,0) as gas_limit,
    -- Source unique ID (genesis has no fact_transactions_id, use tx_hash)
    rt.tx_hash::varchar(16777216) as source_unique_id,
    -- No chain-specific metadata for genesis transactions
    null::variant as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'genesis_parquet' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency
    --
    -- EXCLUDED (immutable): block_number, block_timestamp, transaction_hash,
    --   transaction_index, tx_succeeded, nonce
    -- EXCLUDED (metadata): ingested_at, updated_at, source_system, source_row_hash,
    --   block_date, value/value_precise (derived from value_precise_raw)
    --
    -- INCLUDED (mutable/correctable):
    --   - from_address, to_address (addresses)
    --   - value (source of truth for value — Wei integer)
    --   - gas_used, gas_limit, gas_price (gas fields)
    md5(concat_ws('|',
        coalesce(lower(rt.from_address), ''),
        coalesce(lower(rt.to_address), ''),
        coalesce(rt.value::varchar, ''),
        coalesce(rt.gas_used::varchar, ''),
        coalesce(rt.gas_limit::varchar, ''),
        coalesce(rt.gas_price::varchar, '')
    )) as source_row_hash
from raw_genesis rt
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
