{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_XL')],
    database="BRONZE",
    schema="PROVENANCE"
) }}

{# Bronze layer: Normalize SonarX Provenance priced_transfers to Cosmos gold schema
   - Addresses are Cosmos Bech32 format (pb1...) — stored as-is, lowercased
   - SOURCE_VALUE → amount_raw (atomic units), VALUE → amount (human-readable)
   - USD_VALUE from SonarX pricing
#}

with raw_transfers as (
    select * from {{ ref("raw_provenance_transfers") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'provenance'
        and is_current = true
)

select
    rt.block_height::number(38,0) as block_number,
    rt.datetime::timestamp_ntz as block_timestamp,
    rt.datetime::date as block_date,
    rt.transaction_hash::varchar as transaction_hash,
    rt.transaction_index::number(38,0) as transaction_index,
    rt.event_index::number(38,0) as event_index,
    lower(rt.from_address)::varchar as from_address,
    lower(rt.to_address)::varchar as to_address,
    lower(rt.token_address)::varchar as token_address,
    rt.name::varchar as token_name,
    rt.symbol::varchar as token_symbol,
    rt.source_value::float as amount_raw,
    rt.value::float as amount,
    rt.usd_value::float as usd_value,
    object_construct_keep_null(
        'decoded_event_data', object_construct_keep_null(
            'event_type', 'priced_transfer',
            'decoded_log', object_construct(
                'from', lower(rt.from_address),
                'to', lower(rt.to_address),
                'token_address', lower(rt.token_address),
                'token_name', rt.name,
                'token_symbol', rt.symbol,
                'amount_raw', rt.source_value,
                'amount', rt.value,
                'usd_value', rt.usd_value
            )
        ),
        'source_value_text', rt.source_value_text,
        'block_hash', rt.block_hash
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'sonarx'::varchar as source_system,
    rt.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(rt.transaction_hash, '') || '|' ||
        coalesce(rt.event_index::varchar, '') || '|' ||
        coalesce(rt.from_address, '') || '|' ||
        coalesce(rt.to_address, '') || '|' ||
        coalesce(rt.source_value::varchar, '')
    )::varchar as source_row_hash
from raw_transfers rt
cross join chain_assignment ca
where {{ build_hash_based_filter(
    ['transaction_hash', 'event_index'],
    'source_row_hash', this, 'block_date', lookback_days
) }}
