{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_epoch_reward_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CELO_SMALL', 'NEXTGEN_CELO_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="CELO",
    group="celo"
) }}

-- Bronze layer: Celo epoch validator reward events (synthetic events)
-- Schema-aligned with bronze_celo_events for seamless UNION in Silver
-- Joins to bronze_celo_blocks for block_timestamp (not available in RAW epoch rewards)
--
-- Key conventions:
-- - transaction_index = -1 (legacy convention for synthetic events)
-- - topics already a variant array (not comma-separated like Goldsky)
-- - event_removed = FALSE (synthetic events are never removed)
-- - origin_function_signature = NULL (no originating transaction)
-- - tx_succeeded = NULL (no originating transaction)


with raw_epoch_rewards as (
    select * from {{ ref("raw_celo_epoch_reward_events") }}
    {% if is_incremental() %}
        where block_number not in (select distinct block_number from {{ this }})
    {% endif %}
),

bronze_blocks as (
    select
        block_number,
        block_timestamp
    from {{ ref("bronze_celo_blocks") }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'celo'
        and is_current = true
)

select
    re.block_number::number(38,0) as block_number,
    b.block_timestamp::timestamp_ntz as block_timestamp,
    b.block_timestamp::date as block_date,
    lower(re.transaction_hash)::varchar(16777216) as transaction_hash,
    (-1)::number(38,0) as transaction_index,
    re.log_index::number(38,0) as event_index,
    lower(re.contract_address)::varchar(16777216) as contract_address,
    re.topics::variant as topics,
    re.topics[0]::varchar(16777216) as topic_0,
    re.topics[1]::varchar(16777216) as topic_1,
    re.topics[2]::varchar(16777216) as topic_2,
    re.topics[3]::varchar(16777216) as topic_3,
    re.data::varchar(16777216) as data,
    false::boolean as event_removed,
    nullif(concat(
        coalesce(substring(re.topics[1]::varchar, 3), ''),
        coalesce(substring(re.topics[2]::varchar, 3), ''),
        coalesce(substring(re.topics[3]::varchar, 3), '')
    ), '') as topic_data,
    null::varchar(16777216) as origin_function_signature,
    null::boolean as tx_succeeded,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    md5(concat(re.block_number::varchar, '|', re.log_index::varchar)) as source_unique_id,  -- Synthetic ID for epoch rewards
    null::variant as additional_chain_metadata,  -- No chain-specific event fields for epoch rewards
    'epoch_rewards' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    md5(concat_ws('|',
        coalesce(lower(re.contract_address), ''),
        coalesce(re.topics[0]::varchar, ''),
        coalesce(re.topics[1]::varchar, ''),
        coalesce(re.topics[2]::varchar, ''),
        coalesce(re.topics[3]::varchar, ''),
        coalesce(re.data, '')
    )) as source_row_hash
from raw_epoch_rewards re
inner join bronze_blocks b
    on re.block_number = b.block_number
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
