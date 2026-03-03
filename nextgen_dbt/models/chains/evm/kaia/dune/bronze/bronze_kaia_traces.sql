{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="KAIA",
    group="kaia"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), value conversions, trace_index computation


with raw_traces as (
    select * from {{ ref("raw_kaia_traces") }}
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
    where chain = 'kaia'
        and is_current = true
),

traces_with_hash as (
    select
        -- Schema alignment: Map Dune columns to standardized schema
        rt.BLOCK_NUMBER::number(38,0) as block_number,
        CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rt.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
        rt.BLOCK_DATE::date as block_date,  -- ✅ Dune provides BLOCK_DATE directly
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
        -- Value conversions: Dune provides VALUE in Wei, convert to native token (KLAY)
        (rt.VALUE::float / 1e18)::float as value,
        -- value_precise_raw: Wei as numeric (VALUE is number(38,0) from RAW, VALUE_BINARY is hex string)
        rt.VALUE as value_precise_raw,
        rt.VALUE_BINARY::varchar(16777216) as value_precise,  -- VARCHAR: String representation for human readability
        -- VALUE_BINARY is already hex-encoded in Dune, use as-is for value_hex
        rt.VALUE_BINARY::varchar(16777216) as value_hex,
        rt.GAS::number(38,0) as gas,
        rt.GAS_USED::number(38,0) as gas_used,
        -- ✅ DUNE SIMPLIFICATION: Transaction addresses already in traces!
        lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- From Dune traces (no join needed)
        lower(rt.TX_TO_HEX)::varchar(16777216) as tx_to_address,  -- From Dune traces (no join needed)
        null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide (not used in Core for traces)
        rt.SUCCESS::boolean as trace_succeeded,
        rt.ERROR::varchar(16777216) as error_reason,
        rt.REVERT_REASON::varchar(16777216) as revert_reason,
        rt.TX_SUCCESS::boolean as tx_succeeded,
        md5(concat(lower(rt.TX_HASH_HEX), '|', rt.TRACE_ADDRESS::varchar)) as source_unique_id,
        -- Pack trace-specific fields not in Gold schema into VARIANT
        -- trace_details: EVM trace metadata for CREATE/SELFDESTRUCT/CALL subtypes
        object_construct_keep_null(
            'trace_details', object_construct_keep_null(
                'call_type', rt.CALL_TYPE,                   -- call subtype: call, delegatecall, staticcall, callcode
                'address', lower(rt.ADDRESS_HEX),            -- contract address created by CREATE traces
                'code', rt.CODE_HEX,                         -- bytecode deployed by CREATE traces
                'refund_address', lower(rt.REFUND_ADDRESS_HEX)  -- beneficiary of SELFDESTRUCT traces
            )
        )::variant as additional_chain_metadata,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Metadata
        'dune' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (exclude metadata columns and unique key)
        --
        -- EXCLUDED (immutable blockchain data - never changes once trace is executed):
        --   - block_number (immutable - part of unique key context)
        --   - block_timestamp (immutable - block time never changes)
        --   - transaction_hash (unique key component)
        --   - trace_index (unique key component - computed from TRACE_ADDRESS)
        --   - transaction_index (immutable - position in block)
        --   - identifier (trace_address - immutable - position in execution tree)
        --   - sub_traces (immutable - count of child traces)
        --   - tx_succeeded (immutable - transaction success status)
        --   - trace_succeeded (immutable - trace execution status)
        --   - error_reason, revert_reason (immutable - historical facts about execution)
        --   - tx_from_address, tx_to_address (transaction origin addresses - immutable)
        --
        -- EXCLUDED (metadata/tracking columns):
        --   - ingested_at, updated_at, source_system, source_row_hash
        --   - block_date (computed from Dune's BLOCK_DATE column)
        --   - value, value_precise, value_hex (computed/derived from value_precise_raw)
        --
        -- INCLUDED (mutable/correctable content fields):
        --   - from_address, to_address (trace addresses - could be corrected if misidentified)
        --   - value_precise_raw (source of truth for value - could be corrected)
        --   - input, output (trace execution data - could be corrected if misidentified)
        --   - type (trace operation type - could be corrected if misidentified)
        --   - gas, gas_used (gas calculations - could be corrected if gas calculations were wrong)
        --
        -- Best Practice: Hash only fields that CAN change and represent actual trace content.
        -- Immutable fields add noise without value since they never change for a given (transaction_hash, trace_index).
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

-- Reference: dune/raw/raw_kaia_traces.sql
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

