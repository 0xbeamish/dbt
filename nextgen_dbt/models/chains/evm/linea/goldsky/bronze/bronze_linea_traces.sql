{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_LINEA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_LINEA_SMALL', 'NEXTGEN_LINEA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="LINEA",
    group="linea"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here
-- Schema alignment: Map Goldsky columns to standardized schema


with raw_traces as (
    select * from {{ ref("raw_linea_traces") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Gets 1=1 or input date filter depending on incremental strategy and lookback_days
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id, -- surrogate key of chain and vm_type
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'linea'
        and is_current = true
),

-- Apply hex conversions once for reuse in output columns and hash
converted_traces as (
    select
        -- Pass through raw columns
        rt.block_number,
        rt.block_timestamp,
        rt.transaction_hash,
        rt.transaction_index,
        rt.from_address,
        rt.to_address,
        rt.input,
        rt.output,
        rt.trace_type,
        rt.call_type,
        -- REMOVED: reward_type is a phantom column (removed from RAW — not in Linea parquet, confirmed via LATERAL FLATTEN)
        rt.subtraces,
        rt.value,
        rt.trace_address,
        -- REMOVED: error is a phantom column (removed from RAW — not in Linea parquet, confirmed via LATERAL FLATTEN)
        rt.status,
        rt.id,
        -- Convert hex strings to numbers (computed once, reused below)
        {{ goldsky_hex_to_number('rt.gas') }}::number(38,0) as gas_converted,
        {{ goldsky_hex_to_number('rt.gas_used') }}::number(38,0) as gas_used_converted,
        {{ goldsky_hex_to_number('rt.subtraces', default_value=none) }}::number(38,0) as subtraces_converted,
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted
    from raw_traces rt
),

traces_with_hash as (
    select
        -- Schema alignment: Map Goldsky columns to standardized schema
        ct.block_number::number(38,0) as block_number,
        ct.block_timestamp::timestamp_ntz as block_timestamp,
        ct.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
        lower(ct.transaction_hash)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
        ct.transaction_index::number(38,0) as transaction_index,  -- Standardized naming
        -- Address normalization: lowercase all address columns
        lower(ct.from_address)::varchar(16777216) as from_address,
        lower(ct.to_address)::varchar(16777216) as to_address,
        ct.input::varchar(16777216) as input,
        ct.output::varchar(16777216) as output,
        -- Type: Use trace_type, fallback to call_type
        -- FIX P3-2: Removed reward_type from coalesce — it's a phantom column (not in Linea parquet)
        coalesce(ct.trace_type, ct.call_type)::varchar(16777216) as type,
        concat('[', ct.trace_address, ']')::varchar(16777216) as identifier,  -- Map trace_address to identifier (VM-agnostic naming)
        ct.subtraces_converted as sub_traces,
        -- Value conversions: uses pre-converted value (single source of truth)
        (ct.value_converted::float / 1e18)::float as value,
        -- value_precise_raw: Cast to numeric for downstream numeric comparisons (matches Ethereum/Kaia)
        -- Source type: converted from hex/decimal string via goldsky_hex_to_number macro
        -- Bronze type: NUMERIC (converted for easier numeric operations)
        ct.value_converted as value_precise_raw,
        -- value_precise: Convert Wei to native token units (human-readable, keep as numeric string)
        coalesce((ct.value_converted::float / 1e18)::varchar, '0') as value_precise,  -- VARCHAR: Numeric string representation in native token units
        -- value_hex: Keep original value if it's hex (starts with 0x), otherwise null (can't convert decimal to hex reliably)
        case
            when upper(trim(ct.value)) like '0X%' then trim(ct.value)
            else null
        end::varchar(16777216) as value_hex,
        -- Gas conversions: Uses pre-converted values
        ct.gas_converted as gas,
        ct.gas_used_converted as gas_used,
        -- Transaction addresses: Not provided by Goldsky (will be enriched in Silver via join)
        null::varchar(16777216) as tx_from_address,
        null::varchar(16777216) as tx_to_address,
        -- Origin function signature: Not provided by Goldsky
        null::varchar(16777216) as origin_function_signature,
        -- Trace success: status = 1 means success (Goldsky provides as number)
        case
            when ct.status = 1 then true
            when ct.status = 0 then false
            else null
        end::boolean as trace_succeeded,
        -- Error reason: error is a phantom column in Linea (removed from RAW — not in parquet)
        -- FIX P1-2: Use NULL since error was never populated (confirmed via LATERAL FLATTEN)
        null::varchar(16777216) as error_reason,
        -- Revert reason: Not provided by Goldsky
        null::varchar(16777216) as revert_reason,
        -- Transaction success: Not provided in traces (will be enriched in Silver if needed)
        null::boolean as tx_succeeded,
        ct.id::varchar(16777216) as source_unique_id,
        null::variant as additional_chain_metadata,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Metadata
        'goldsky' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash: Hash only mutable/correctable fields for change detection
        -- Uses pre-converted values to guarantee consistency with output columns
        -- Excluded: Immutable blockchain data (block/tx/trace identifiers, timestamps, status fields), metadata (ingested_at, updated_at, computed/derived fields)
        -- Included: Mutable content (addresses, value_precise_raw, input, output, type, gas fields)
        md5(concat_ws('|',
            coalesce(lower(ct.from_address), ''),
            coalesce(lower(ct.to_address), ''),
            coalesce(ct.value_converted::varchar, ''),
            coalesce(ct.input, ''),
            coalesce(ct.output, ''),
            coalesce(coalesce(ct.trace_type, ct.call_type), ''),  -- FIX P3-2: Removed phantom reward_type
            coalesce(ct.gas_converted::varchar, ''),
            coalesce(ct.gas_used_converted::varchar, '')
        )) as source_row_hash
    from converted_traces ct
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

-- Reference: goldsky/raw/raw_linea_traces.sql
-- Date-based incremental filter applied on source (raw_traces CTE) for performance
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
