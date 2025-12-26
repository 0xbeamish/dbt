{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="KAIA"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), value conversions, trace_index computation

with raw_traces as (
    select * from {{ ref("raw_kaia_traces") }}
    where {{ date_based_incremental_filter(date_column='BLOCK_TIME', lookback_days=3) }}
),

raw_transactions as (
    -- Join to get origin_function_signature
    select
        HASH_HEX,
        BLOCK_NUMBER,
        -- Extract function signature from DATA_HEX (first 4 bytes = 0x + 8 hex chars)
        case
            when length(DATA_HEX) >= 10 then substring(DATA_HEX, 1, 10)
            else null
        end::varchar(16777216) as origin_function_signature
    from {{ ref("raw_kaia_transactions") }}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("dim_chains") }}
    where chain = 'kaia'
        and is_current = true
)

select
    -- Schema alignment: Map Dune columns to standardized schema
    rt.BLOCK_NUMBER::number(38,0) as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rt.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
    rt.BLOCK_DATE::date as block_date,  -- ✅ Dune provides BLOCK_DATE directly
    lower(rt.TX_HASH_HEX)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
    rt.TX_INDEX::number(38,0) as transaction_index,  -- Standardized naming
    -- Compute trace_index using row_number() over TRACE_ADDRESS
    -- TRACE_ADDRESS is a JSON array string like "[0, 1, 2]" - use it for ordering
    row_number() over (
        partition by rt.TX_HASH_HEX
        order by rt.TRACE_ADDRESS::string
    )::number(19,0) as trace_index,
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
    -- Cast value_precise_raw to numeric for downstream numeric comparisons
    -- Source type: VARCHAR(16777216) (preserves exact precision as string)
    -- Bronze type: NUMERIC (converted for easier numeric operations)
    try_to_number(rt.VALUE_BINARY) as value_precise_raw,
    rt.VALUE_BINARY::varchar(16777216) as value_precise,  -- VARCHAR: String representation for human readability
    -- VALUE_BINARY is already hex-encoded in Dune, use as-is for value_hex
    rt.VALUE_BINARY::varchar(16777216) as value_hex,
    rt.GAS::number(38,0) as gas,
    rt.GAS_USED::number(38,0) as gas_used,
    -- Address normalization: lowercase origin addresses
    lower(rt.TX_FROM_HEX)::varchar(16777216) as origin_from_address,
    lower(rt.TX_TO_HEX)::varchar(16777216) as origin_to_address,
    -- Join to transactions for missing fields
    coalesce(t.origin_function_signature, null)::varchar(16777216) as origin_function_signature,
    rt.SUCCESS::boolean as trace_succeeded,
    rt.ERROR::varchar(16777216) as error_reason,
    rt.REVERT_REASON::varchar(16777216) as revert_reason,
    rt.TX_SUCCESS::boolean as tx_succeeded,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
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
    --   - origin_function_signature (immutable - from transaction, not trace)
    --
    -- EXCLUDED (metadata/tracking columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - block_date (computed from Dune's BLOCK_DATE column)
    --   - value, value_precise, value_hex (computed/derived from value_precise_raw)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - from_address, to_address (trace addresses - could be corrected if misidentified)
    --   - origin_from_address, origin_to_address (transaction origin addresses - could be corrected if misidentified)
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
        coalesce(lower(rt.TX_FROM_HEX), ''),
        coalesce(lower(rt.TX_TO_HEX), ''),
        coalesce(rt.VALUE_BINARY::varchar, ''),  -- Use original raw value_precise_raw (source of truth)
        coalesce(rt.INPUT_HEX, ''),
        coalesce(rt.OUTPUT_HEX, ''),
        coalesce(rt.TYPE, ''),
        coalesce(rt.GAS::varchar, ''),
        coalesce(rt.GAS_USED::varchar, '')
    )) as source_row_hash
-- Reference: dune/raw/raw_kaia_traces.sql
-- Timestamp filter applied on source (raw_traces CTE) for performance
-- Hash-based filter below handles change detection
from raw_traces rt
left join raw_transactions t
    on lower(rt.TX_HASH_HEX) = lower(t.HASH_HEX)
    and rt.BLOCK_NUMBER = t.BLOCK_NUMBER
cross join chain_assignment c
where {{ hash_based_incremental_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash') }}

