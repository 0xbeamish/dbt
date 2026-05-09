{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    snowflake_warehouse='NEXTGEN_KATANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KATANA_SMALL', 'NEXTGEN_KATANA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="KATANA",
    group="katana"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing.
-- Schema alignment: Map Dune columns to standardized schema.
-- Transformations: LOWER(), CONVERT_TIMEZONE(), value conversions, trace_index computation.

with raw_traces as (
    select * from {{ ref("raw_katana_traces") }}
    where {{ build_date_cte_filter(
        date_column='BLOCK_DATE',
        lookback_days=lookback_days
    ) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'katana'
        and is_current = true
),

-- Precompute hex→number conversion for Dune's VALUE_BINARY field.
-- VALUE_BINARY arrives as a zero-padded hex string. Snowflake's try_to_number
-- without a format mask treats hex input as NULL, so the legacy pattern
--   try_to_number(VALUE_BINARY)
-- silently produced NULLs on every row. Snowflake's hex format ('XXX...') is
-- capped at 38 characters, but uint256 values are 64 chars zero-padded; we
-- strip leading zeros with ltrim to bring length under 38, then use
-- repeat('X', len) as the format string. Safe for all real-world wei values.
converted_values as (
    select
        *,
        try_to_number(
            nullif(ltrim(nullif(trim(VALUE_BINARY), ''), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(nullif(trim(VALUE_BINARY), ''), '0'), '')), 1))
        ) as value_wei  -- NULL when VALUE_BINARY is NULL, empty, or all zeros
    from raw_traces
),

traces_with_hash as (
    select
        -- Schema alignment: Map Dune columns to standardized schema
        rt.BLOCK_NUMBER::number(38,0) as block_number,
        CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rt.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
        rt.BLOCK_DATE::date as block_date,
        lower(rt.TX_HASH_HEX)::varchar(16777216) as transaction_hash,
        rt.TX_INDEX::number(38,0) as transaction_index,
        -- Address normalization: lowercase all address columns
        lower(rt.FROM_HEX)::varchar(16777216) as from_address,
        lower(rt.TO_HEX)::varchar(16777216) as to_address,
        rt.INPUT_HEX::varchar(16777216) as input,
        rt.OUTPUT_HEX::varchar(16777216) as output,
        rt.TYPE::varchar(16777216) as type,
        rt.TRACE_ADDRESS::varchar(16777216) as identifier,  -- Map TRACE_ADDRESS to identifier (VM-agnostic naming)
        rt.SUB_TRACES::number(18,0) as sub_traces,
        -- Value conversions: Dune provides VALUE as FLOAT in Wei; convert to native token (ETH) units.
        -- Overflow guard: failed traces can carry VALUE=max_uint256 (~1.16e77), which exceeds
        -- number(38,0) precision. NULL out impossible values before conversion to avoid silent truncation.
        -- NO FLOAT truncation on valid values — hard rule for this chain.
        case
            when rt.VALUE > 1e38 then null
            else (rt.VALUE / 1e18)::float
        end as value,
        -- value_precise_raw: Wei integer parsed from VALUE_BINARY hex string in converted_values CTE.
        -- coalesce to 0 so missing/all-zero wei still emit a numeric, matching the kaia precedent.
        coalesce(rt.value_wei, 0)::number(38,0) as value_precise_raw,
        coalesce(rt.value_wei::varchar, '0') as value_precise,  -- Wei numeric string for full precision
        rt.VALUE_BINARY::varchar(16777216) as value_hex,  -- VALUE_BINARY already hex-encoded; use as-is
        rt.GAS::number(38,0) as gas,
        rt.GAS_USED::number(38,0) as gas_used,
        -- DUNE SIMPLIFICATION: Transaction addresses already in traces
        lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address,
        lower(rt.TX_TO_HEX)::varchar(16777216) as tx_to_address,
        null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide for traces (not used in Core)
        rt.SUCCESS::boolean as trace_succeeded,
        rt.ERROR::varchar(16777216) as error_reason,
        rt.REVERT_REASON::varchar(16777216) as revert_reason,
        rt.TX_SUCCESS::boolean as tx_succeeded,
        md5(concat(lower(rt.TX_HASH_HEX), '|', rt.TRACE_ADDRESS::varchar)) as source_unique_id,
        null::variant as additional_chain_metadata,
        c.artemis_chain_id,
        c.chain,
        c.vm_type,
        'dune' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (excludes metadata columns and unique key).
        md5(concat_ws('|',
            coalesce(lower(rt.FROM_HEX), ''),
            coalesce(lower(rt.TO_HEX), ''),
            coalesce(rt.VALUE_BINARY::varchar, ''),  -- Original raw value_precise_raw (source of truth, full precision)
            coalesce(rt.INPUT_HEX, ''),
            coalesce(rt.OUTPUT_HEX, ''),
            coalesce(rt.TYPE, ''),
            coalesce(rt.GAS::varchar, ''),
            coalesce(rt.GAS_USED::varchar, '')
        )) as source_row_hash
    from converted_values rt
    cross join chain_assignment c
),

-- trace_index: Goldsky/Dune don't provide a native trace_index, so we compute via ROW_NUMBER.
-- identifier is a JSON array string like "[0, 1, 2]" representing the trace call path.
-- Must sort as JSON array, not string — string sort misorders multi-digit indices
-- (e.g., "[0,1,10]" < "[0,1,2]" lexicographically, but [0,1,2] should precede numerically).
traces_with_index as (
    select
        *,
        row_number() over (
            partition by transaction_hash
            order by coalesce(try_parse_json(identifier), parse_json('[]'))
        )::number(19,0) as trace_index
    from traces_with_hash
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    trace_index,
    from_address,
    to_address,
    input,
    output,
    type,
    identifier,
    sub_traces,
    value,
    value_precise_raw,
    value_precise,
    value_hex,
    gas,
    gas_used,
    tx_from_address,
    tx_to_address,
    origin_function_signature,
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    source_unique_id,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
from traces_with_index
