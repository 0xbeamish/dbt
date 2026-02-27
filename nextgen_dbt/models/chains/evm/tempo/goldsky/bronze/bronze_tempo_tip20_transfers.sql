{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_tip20_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TEMPO_SMALL', 'NEXTGEN_TEMPO_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="TEMPO",
    group="tempo"
) }}

-- Bronze layer: Normalize raw TIP-20 transfers + address normalization + decoded JSON + row hashing
-- TIP-20 is Tempo's enshrined stablecoin token standard optimized for payments
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here
-- Note: Chain metadata join deferred to later implementation phase


with raw_tip20_transfers as (
    select * from {{ ref("raw_tempo_tip20_transfers") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

-- Apply conversions once for reuse in output columns and hash
converted_transfers as (
    select
        -- Pass through raw columns
        rt.*,
        -- Convert numeric string fields (computed once, reused below)
        {{ goldsky_hex_to_number('rt.amount', default_value=0) }} as amount_converted
    from raw_tip20_transfers rt
)

select
    -- Schema alignment: Map Goldsky columns to standardized schema
    ct.block_number::number(38,0) as block_number,
    ct.block_timestamp::timestamp_ntz as block_timestamp,
    ct.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    lower(ct.transaction_hash)::varchar(16777216) as transaction_hash,
    ct.transaction_index::number(38,0) as transaction_index,
    ct.log_index::number(38,0) as event_index,  -- Standardized naming: event_index (matches events model)
    -- Address normalization: lowercase all address columns
    lower(ct.contract_address)::varchar(16777216) as contract_address,
    lower(ct.sender)::varchar(16777216) as sender,
    lower(ct.recipient)::varchar(16777216) as recipient,
    -- Amount: raw string and converted number
    ct.amount::varchar(16777216) as amount_raw,  -- Keep original string for precision
    ct.amount_converted as amount,  -- Converted to number
    -- Pre-decoded transfer data packed into additional_chain_metadata (matches Optimism genesis pattern)
    -- decoded_log keys: from, to, value (matches decode_evm_event_log_v5 output for Transfer signature)
    -- Silver consumes via COALESCE(tip20.additional_chain_metadata, e.additional_chain_metadata)
    object_construct_keep_null(
        'decoded_event_data', object_construct_keep_null(
            'event_type', 'tip20_transfer',
            'decoded_log', object_construct(
                'from', lower(ct.sender),
                'to', lower(ct.recipient),
                'value', ct.amount_converted
            )
        )
    ) as additional_chain_metadata,
    -- Metadata
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Excluded: Immutable blockchain data (block/tx identifiers, timestamps), metadata (ingested_at, updated_at)
    -- Included: Mutable content (contract_address, sender, recipient, amount)
    md5(concat_ws('|',
        coalesce(lower(ct.contract_address), ''),
        coalesce(lower(ct.sender), ''),
        coalesce(lower(ct.recipient), ''),
        coalesce(ct.amount_converted::varchar, '')
    )) as source_row_hash
-- Reference: goldsky/raw/raw_tempo_tip20_transfers.sql
-- Date-based incremental filter applied on source (raw_tip20_transfers CTE) for performance
-- Hash-based filter below handles change detection
from converted_transfers ct
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
