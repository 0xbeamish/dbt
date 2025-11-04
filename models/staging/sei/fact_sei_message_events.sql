{{
    config(
        snowflake_warehouse="SEI_LG",
        materialized="incremental",
        unique_key=["transaction_hash", "message_index", "event_index", 'attribute_index'],
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -10, sysdate())"
        ],
    )
}}

select
    block_height as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_timestamp) as block_timestamp,
    tx_id as transaction_hash,
    coalesce(message_index, -1) as message_index,
    event_index,
    attribute_index,
    event_type,
    attribute_key,
    attribute_value
from zksync_dune.sei.cosmos_message_events
{% if is_incremental() %}
    where block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
qualify(row_number() over (partition by transaction_hash, coalesce(message_index, -1), event_index, attribute_index order by block_timestamp) = 1)
