{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_SEI_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SEI_SMALL', 'NEXTGEN_SEI_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="SEI",
    group="sei"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), value conversions, trace_index computation


with raw_traces as (
    select * from {{ ref("raw_sei_traces") }}
    -- Use BLOCK_DATE (DATE column) - easier and computed upstream
    where {{ build_date_cte_filter(
        date_column='BLOCK_DATE',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'sei'
        and is_current = true
),

traces_with_hash as (
    select
        -- Schema alignment: Map Dune columns to standardized schema
        rt.BLOCK_NUMBER::number(38,0) as block_number,
        CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rt.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
        rt.BLOCK_DATE::date as block_date,  -- Dune provides BLOCK_DATE directly
        lower(rt.TX_HASH_HEX)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
        rt.TX_INDEX::number(38,0) as transaction_index,  -- Standardized naming
        -- Address normalization: lowercase all address columns
        lower(rt.FROM_HEX)::varchar(16777216) as from_address,
        lower(rt.TO_HEX)::varchar(16777216) as to_address,
        rt.INPUT_HEX::varchar(16777216) as input,
        rt.OUTPUT_HEX::varchar(16777216) as output,
        rt.TYPE::varchar(16777216) as type,
        rt.TRACE_ADDRESS::varchar(16777216) as identifier,  -- Map TRACE_ADDRESS to identifier (VM-agnostic naming)
        rt.SUB_TRACES::number(18,0) as sub_traces,
        -- Value conversions: Dune provides VALUE in Wei, convert to native token (SEI)
        -- Overflow guard: 1 row has VALUE=1.16e77 (max uint256 from failed trace, SUCCESS=false)
        -- number(38,0) max is ~9.99e37; NULL out impossible values before conversion
        case
            when rt.VALUE > 1e38 then null
            else (rt.VALUE / 1e18)::float
        end as value,
        -- Cast value_precise_raw to numeric for downstream numeric comparisons
        -- Source type: VARCHAR(16777216) (preserves exact precision as string)
        -- Bronze type: NUMERIC (converted for easier numeric operations)
        try_to_number(rt.VALUE_BINARY) as value_precise_raw,
        rt.VALUE_BINARY::varchar(16777216) as value_precise,  -- VARCHAR: String representation for human readability
        -- VALUE_BINARY is already hex-encoded in Dune, use as-is for value_hex
        rt.VALUE_BINARY::varchar(16777216) as value_hex,
        rt.GAS::number(38,0) as gas,
        rt.GAS_USED::number(38,0) as gas_used,
        -- DUNE SIMPLIFICATION: Transaction addresses already in traces!
        lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- From Dune traces (no join needed)
        lower(rt.TX_TO_HEX)::varchar(16777216) as tx_to_address,  -- From Dune traces (no join needed)
        null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide (not used in Core for traces)
        rt.SUCCESS::boolean as trace_succeeded,
        rt.ERROR::varchar(16777216) as error_reason,
        rt.REVERT_REASON::varchar(16777216) as revert_reason,
        rt.TX_SUCCESS::boolean as tx_succeeded,
        md5(concat(lower(rt.TX_HASH_HEX), '|', rt.TRACE_ADDRESS::varchar)) as source_unique_id,
        null::variant as additional_chain_metadata,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Metadata
        'dune' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (exclude metadata columns and unique key)
        -- INCLUDED (mutable/correctable content fields):
        --   - from_address, to_address (trace addresses - could be corrected if misidentified)
        --   - value_precise_raw (source of truth for value - could be corrected)
        --   - input, output (trace execution data - could be corrected if misidentified)
        --   - type (trace operation type - could be corrected if misidentified)
        --   - gas, gas_used (gas calculations - could be corrected if gas calculations were wrong)
        md5(concat_ws('|',
            coalesce(lower(rt.FROM_HEX), ''),
            coalesce(lower(rt.TO_HEX), ''),
            coalesce(rt.VALUE_BINARY::varchar, ''),  -- Use original raw value_precise_raw (source of truth)
            coalesce(rt.INPUT_HEX, ''),
            coalesce(rt.OUTPUT_HEX, ''),
            coalesce(rt.TYPE, ''),
            coalesce(rt.GAS::varchar, ''),
            coalesce(rt.GAS_USED::varchar, '')
        )) as source_row_hash
    from raw_traces rt
    cross join chain_assignment c
),

-- trace_index: Goldsky/Dune don't provide a native trace_index, so we compute via ROW_NUMBER.
-- identifier is a JSON array string like "[0, 1, 2]" representing the trace call path.
-- Must sort as JSON array, not string — string sort miorders multi-digit indices
-- (e.g., "[0,1,10]" < "[0,1,2]" lexicographically, but [0,1,2] should precede numerically).
traces_with_index as (
    select
        *,
        row_number() over (
            partition by transaction_hash
            order by coalesce(try_parse_json(identifier), parse_json('[]'))  -- numeric array sort
        )::number(19,0) as trace_index
    from traces_with_hash
)

-- Reference: dune/raw/raw_sei_traces.sql
-- Timestamp filter applied on source (raw_traces CTE) for performance
-- Hash-based filter below handles change detection
select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    trace_index,  -- Computed in traces_with_index CTE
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
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
