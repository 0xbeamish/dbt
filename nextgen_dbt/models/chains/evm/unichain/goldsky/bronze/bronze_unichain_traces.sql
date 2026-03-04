{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_UNICHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_MEDIUM', 'NEXTGEN_UNICHAIN_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="UNICHAIN",
    group="unichain"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here


with raw_traces as (
    select * from {{ ref("raw_unichain_traces") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'unichain'
        and is_current = true
),

converted_traces as (
    select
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
        -- REMOVED: reward_type is a phantom column (removed from RAW — not in Unichain parquet, confirmed via LATERAL FLATTEN)
        rt.subtraces,
        rt.value,
        rt.trace_address,
        -- REMOVED: error is a phantom column (removed from RAW — not in Unichain parquet, confirmed via LATERAL FLATTEN)
        rt.status,
        rt.id,
        -- Convert hex strings to numbers
        {{ goldsky_hex_to_number('rt.gas') }}::number(38,0) as gas_converted,
        {{ goldsky_hex_to_number('rt.gas_used') }}::number(38,0) as gas_used_converted,
        {{ goldsky_hex_to_number('rt.subtraces', default_value=none) }}::number(38,0) as subtraces_converted,
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted
    from raw_traces rt
),

traces_with_hash as (
    select
        ct.block_number::number(38,0) as block_number,
        ct.block_timestamp::timestamp_ntz as block_timestamp,
        ct.block_timestamp::date as block_date,
        lower(ct.transaction_hash)::varchar(16777216) as transaction_hash,
        ct.transaction_index::number(38,0) as transaction_index,
        lower(ct.from_address)::varchar(16777216) as from_address,
        lower(ct.to_address)::varchar(16777216) as to_address,
        ct.input::varchar(16777216) as input,
        ct.output::varchar(16777216) as output,
        -- Type: Use trace_type, fallback to call_type
        -- FIX P0-1: Removed reward_type from coalesce — it's a phantom column (not in Unichain parquet)
        coalesce(ct.trace_type, ct.call_type)::varchar(16777216) as type,
        concat('[', ct.trace_address, ']')::varchar(16777216) as identifier,
        ct.subtraces_converted as sub_traces,
        (ct.value_converted::float / 1e18)::float as value,
        ct.value_converted as value_precise_raw,
        coalesce((ct.value_converted::float / 1e18)::varchar, '0') as value_precise,
        case
            when upper(trim(ct.value)) like '0X%' then trim(ct.value)
            else null
        end::varchar(16777216) as value_hex,
        ct.gas_converted as gas,
        ct.gas_used_converted as gas_used,
        -- Transaction addresses: Not provided by Goldsky (enriched in Silver via join)
        null::varchar(16777216) as tx_from_address,
        null::varchar(16777216) as tx_to_address,
        null::varchar(16777216) as origin_function_signature,
        -- Trace success: status = 1 means success
        case
            when ct.status = 1 then true
            when ct.status = 0 then false
            else null
        end::boolean as trace_succeeded,
        -- Error reason: error is a phantom column in Unichain (removed from RAW — not in parquet)
        -- FIX P0-2: Use NULL since error was never populated (confirmed via LATERAL FLATTEN)
        null::varchar(16777216) as error_reason,
        null::varchar(16777216) as revert_reason,
        null::boolean as tx_succeeded,
        ct.id::varchar(16777216) as source_unique_id,
        null::variant as additional_chain_metadata,
        -- Chain metadata
        c.artemis_chain_id,
        c.chain,
        c.vm_type,
        -- Metadata
        'goldsky' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash: Mutable content fields only
        md5(concat_ws('|',
            coalesce(lower(ct.from_address), ''),
            coalesce(lower(ct.to_address), ''),
            coalesce(ct.value_converted::varchar, ''),
            coalesce(ct.input, ''),
            coalesce(ct.output, ''),
            coalesce(coalesce(ct.trace_type, ct.call_type), ''),  -- FIX P0-1: Removed phantom reward_type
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
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
