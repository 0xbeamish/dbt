{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_UNICHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_SMALL', 'NEXTGEN_UNICHAIN_XL')],
    database="GOLD",
    schema="UNICHAIN"
) }}

-- Gold layer: Production-grade EVM events (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions


with silver_events as (
    select * from {{ ref("silver_unichain_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    tx_from_address,
    tx_to_address,
    artemis_chain_id,
    chain,
    vm_type,
    has_override,
    override_event_type,
    override_decoded_log,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from silver_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
