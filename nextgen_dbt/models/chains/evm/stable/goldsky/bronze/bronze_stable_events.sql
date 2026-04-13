{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_STABLE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_STABLE_SMALL', 'NEXTGEN_STABLE_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="STABLE",
    group="stable"
) }}

with raw_events as (
    select * from {{ ref("raw_stable_events") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'stable'
        and is_current = true
),

events_with_hash as (
    select
    re.block_number::number(38,0) as block_number,
    re.block_timestamp::timestamp_ntz as block_timestamp,
    re.block_timestamp::date as block_date,
    lower(re.transaction_hash)::varchar(16777216) as transaction_hash,
    re.transaction_index::number(38,0) as transaction_index,
    re.log_index::number(38,0) as event_index,
    lower(re.contract_address)::varchar(16777216) as contract_address,
    SPLIT(re.topics, ',')::variant as topics,
    nullif(split_part(re.topics, ',', 1), '')::varchar(16777216) as topic_0,
    nullif(split_part(re.topics, ',', 2), '')::varchar(16777216) as topic_1,
    nullif(split_part(re.topics, ',', 3), '')::varchar(16777216) as topic_2,
    nullif(split_part(re.topics, ',', 4), '')::varchar(16777216) as topic_3,
    re.data::varchar(16777216) as data,
    false::boolean as event_removed,
    nullif(concat(
        coalesce(substring(nullif(split_part(re.topics, ',', 2), ''), 3), ''),
        coalesce(substring(nullif(split_part(re.topics, ',', 3), ''), 3), ''),
        coalesce(substring(nullif(split_part(re.topics, ',', 4), ''), 3), '')
    ), '') as topic_data,
    null::varchar(16777216) as origin_function_signature,
    null::boolean as tx_succeeded,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    re.id::varchar(16777216) as source_unique_id,
    null::variant as additional_chain_metadata,
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    md5(concat_ws('|',
        coalesce(lower(re.contract_address), ''),
        coalesce(nullif(split_part(re.topics, ',', 1), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 2), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 3), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 4), ''), ''),
        coalesce(re.data, '')
    )) as source_row_hash
from raw_events re
cross join chain_assignment c
)

select * from events_with_hash
