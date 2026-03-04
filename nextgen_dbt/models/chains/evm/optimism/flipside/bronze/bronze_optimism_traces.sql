{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_OPTIMISM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_MEDIUM', 'NEXTGEN_OPTIMISM_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="OPTIMISM",
    group="optimism"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing


with raw_traces as (
    select * from {{ ref("raw_optimism_traces") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'optimism'
        and is_current = true
)

select
    -- Keep same schema as RAW, only perform renames (maintain column order from CSV)
        r.block_number,
        r.block_timestamp,
        r.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
        r.tx_hash as transaction_hash,  -- Standardized naming: transaction_hash (matches events model)
        r.tx_position as transaction_index,  -- Standardized naming: transaction_index (matches events model)
        r.trace_index,
        -- Address normalization: lowercase all address columns
        lower(r.from_address) as from_address,
        lower(r.to_address) as to_address,
        r.input,
        r.output,
        r.type,
        r.trace_address as identifier,  -- Map TRACE_ADDRESS to identifier (standard schema name)
        r.sub_traces,
        r.value,
        -- Cast value_precise_raw to numeric for downstream numeric comparisons
        -- Source type: VARCHAR(16777216) (preserves exact precision as string)
        -- Bronze type: NUMERIC (converted for easier numeric operations)
        try_to_number(r.value_precise_raw) as value_precise_raw,
        r.value_precise,
        r.value_hex,
        r.gas,
        r.gas_used,
        lower(r.origin_from_address) as tx_from_address,  -- Renamed from origin_from_address (Flipside provides in RAW)
        lower(r.origin_to_address) as tx_to_address,  -- Renamed from origin_to_address (Flipside provides in RAW)
        r.origin_function_signature,  -- Flipside provides in RAW (has data)
        r.trace_succeeded,
        r.error_reason,
        r.revert_reason,
        r.tx_succeeded,
        r.fact_traces_id as source_unique_id,
        null::variant as additional_chain_metadata,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Metadata
        'flipside' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (exclude metadata columns and unique key)
        md5(concat_ws('|',
            coalesce(lower(r.from_address), ''),
            coalesce(lower(r.to_address), ''),
            coalesce(r.value_precise_raw::varchar, ''),  -- Use original raw value_precise_raw (source of truth)
            coalesce(r.input, ''),
            coalesce(r.output, ''),
            coalesce(r.type, ''),
            coalesce(r.gas::varchar, ''),
            coalesce(r.gas_used::varchar, '')
        )) as source_row_hash
-- Reference: flipside/raw/raw_optimism_traces.sql
-- Date-based incremental filter applied on source (raw_traces CTE) for performance (works with timestamp columns)
-- Hash-based filter below handles change detection
from raw_traces r
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
