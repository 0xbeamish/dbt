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
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CELO_SMALL', 'NEXTGEN_CELO_XL')],
    database="SILVER",
    schema="CELO"
) }}

-- Silver layer: ACTIVE for Celo events (exception to optimization pattern)
-- Goldsky does NOT provide tx_from/tx_to in logs (unlike Dune), so we join to transactions
-- Epoch reward events: ADDITIVE UNION gated by {%- raw -%}{% if not is_incremental() %}{%- endraw -%}
--   - Epoch rewards are synthetic events with no matching transaction (transaction_index = -1)
--   - Added AFTER the INNER JOIN (would be dropped by the join)
--   - tx_from_address/tx_to_address set to NULL for epoch rewards
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md


with bronze_events as (
    select * from {{ ref("bronze_celo_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

bronze_transactions as (
    select * from {{ ref("bronze_celo_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

events_enriched as (
    -- Join to bronze_celo_transactions for tx_from/tx_to enrichment
    -- bronze_celo_transactions has ALL blocks (including pre-31M from Goldsky)
    -- We only need from_address/to_address which are correct in Goldsky (DQ issue was gas_price only)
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
        e.origin_function_signature,
        e.tx_succeeded,
        e.topic_data,
        lower(t.from_address) as tx_from_address,
        lower(t.to_address) as tx_to_address,
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        md5(concat_ws('|',
            e.source_row_hash,
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), '')
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as updated_at
    from bronze_events e
    inner join bronze_transactions t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
),

{% if not is_incremental() %}
epoch_rewards as (
    -- Epoch reward events: synthetic events with no matching transaction
    -- Added with NULL tx_from/tx_to and recomputed Silver-level source_row_hash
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
        e.origin_function_signature,
        e.tx_succeeded,
        e.topic_data,
        null::varchar(16777216) as tx_from_address,
        null::varchar(16777216) as tx_to_address,
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        md5(concat_ws('|',
            e.source_row_hash,
            '',
            ''
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as updated_at
    from {{ ref("bronze_celo_epoch_reward_events") }} e
),
{% endif %}

unified_events as (
    select * from events_enriched
    {% if not is_incremental() %}
    union all
    select * from epoch_rewards
    {% endif %}
)

select * from unified_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
