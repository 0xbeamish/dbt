{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_genesis_traces",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="ETHEREUM",
    group="ethereum"
) }}

-- Bronze layer: Synthetic trace rows representing Ethereum's 8,893 genesis allocations (2015-07-29).
-- Mirrors the bronze_ethereum_genesis_transactions pattern: materializes once on full-refresh
-- (incremental filter excludes 2015-07-29), then UNION'd into silver_ethereum_traces so the
-- unified fact_evm_traces layer sees genesis as just another historical trace.
--
-- Why synthesize traces for a one-time event? fact_evm_native_transfers is capability-driven:
-- chains with 'traces' in their evm_chains_config().enabled_facts consume fact_evm_traces as
-- their canonical native-transfer source. Without this model, block 0 (genesis) would disappear
-- from native-transfer output for Ethereum — Flipside's ez_native_transfers starts at block
-- 46147, and genesis has no real trace rows anywhere. This layer generates trace-shaped rows
-- from the genesis Parquet so downstream code stays uniform (no per-chain genesis branch).
--
-- Synthesis rules (deterministic, immutable):
--   type='CALL', trace_index=0, tx_succeeded=true, trace_succeeded=true
--   gas=0, gas_used=0, identifier=NULL, sub_traces=0, input/output=NULL
--   value_precise_raw = rt.value (already Wei integer in genesis parquet)
--   value = rt.value / 1e18 (ETH)
--   tx_from_address/tx_to_address mirror from/to (genesis is EOA-only, no forwarding)
--
-- RAW source columns (11): block_number, block_timestamp, from_address, to_address,
--   value, gas_limit, gas_price, gas_used, nonce, transaction_index, tx_hash

with raw_genesis as (
    -- Genesis is immutable (8,893 rows from block 0). Incremental runs are a no-op —
    -- re-reading raw and appending would only accumulate duplicates in this delete+insert
    -- table (see bronze_ethereum_genesis_transactions for the same pattern). On first
    -- materialization or --full-refresh (allow_full_refresh_chains=true), all rows pass through.
    select * from {{ ref("raw_ethereum_genesis_transactions") }}
    {% if is_incremental() %}
    where 1=0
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
    rt.block_number::number(38,0) as block_number,
    -- Genesis timestamp: hardcoded to match bronze_ethereum_genesis_transactions.
    -- See that model's header for rationale (2015-07-29 is synthetic, distinct from
    -- block 1's real 2015-07-30 timestamp).
    '2015-07-29 00:00:00'::timestamp_ntz as block_timestamp,
    '2015-07-29'::date as block_date,
    lower(rt.tx_hash)::varchar(16777216) as transaction_hash,
    rt.transaction_index::number(38,0) as transaction_index,
    0::number(19,0) as trace_index,  -- Synthetic: one top-level trace per genesis tx
    lower(rt.from_address)::varchar(16777216) as from_address,
    lower(rt.to_address)::varchar(16777216) as to_address,
    null::varchar(16777216) as input,
    null::varchar(16777216) as output,
    'CALL'::varchar(16777216) as type,
    null::varchar(16777216) as identifier,  -- No trace_address for synthetic top-level trace
    0::number(38,0) as sub_traces,
    (rt.value::float / 1e18)::float as value,
    rt.value::number(38,0) as value_precise_raw,  -- Wei integer
    coalesce((rt.value::float / 1e18)::varchar, '0')::varchar(16777216) as value_precise,
    null::varchar(16777216) as value_hex,
    0::number(38,0) as gas,
    0::number(38,0) as gas_used,  -- Genesis had no execution cost
    lower(rt.from_address)::varchar(16777216) as tx_from_address,
    lower(rt.to_address)::varchar(16777216) as tx_to_address,
    null::varchar(16777216) as origin_function_signature,
    true as trace_succeeded,
    null::varchar(16777216) as error_reason,
    null::varchar(16777216) as revert_reason,
    true as tx_succeeded,
    rt.tx_hash::varchar(16777216) as source_unique_id,
    null::variant as additional_chain_metadata,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'genesis_parquet' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Same hash shape as bronze_ethereum_traces: MD5 of mutable content fields only.
    -- All synthesis values are deterministic, so the hash is stable across re-runs.
    md5(concat_ws('|',
        coalesce(lower(rt.from_address), ''),
        coalesce(lower(rt.to_address), ''),
        coalesce(rt.value::varchar, ''),
        '',  -- input
        '',  -- output
        'CALL',
        '0',  -- gas
        '0'   -- gas_used
    )) as source_row_hash
from raw_genesis rt
cross join chain_assignment c
