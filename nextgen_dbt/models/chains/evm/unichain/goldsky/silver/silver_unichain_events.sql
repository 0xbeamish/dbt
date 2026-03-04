{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_UNICHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_MEDIUM', 'NEXTGEN_UNICHAIN_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="SILVER",
    schema="UNICHAIN",
    group="unichain"
) }}

-- Silver layer: ACTIVE for Unichain events
-- Goldsky does NOT provide tx_from/tx_to in logs, so we join to transactions


with bronze_events as (
    select * from {{ ref("bronze_unichain_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

bronze_transactions as (
    select * from {{ ref("bronze_unichain_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

events_enriched as (
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topics,
        e.topic_0,
        e.topic_1,
        e.topic_2,
        e.topic_3,
        e.data,
        e.event_removed,
        t.origin_function_signature,
        t.tx_succeeded,
        e.topic_data,
        lower(t.from_address) as tx_from_address,
        lower(t.to_address) as tx_to_address,
        e.source_unique_id,
        e.additional_chain_metadata,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        md5(concat_ws('|',
            e.source_row_hash,
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), ''),
            coalesce(t.origin_function_signature, ''),
            coalesce(t.tx_succeeded::varchar, '')
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as updated_at
    from bronze_events e
    left join bronze_transactions t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
)

select * from events_enriched
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
