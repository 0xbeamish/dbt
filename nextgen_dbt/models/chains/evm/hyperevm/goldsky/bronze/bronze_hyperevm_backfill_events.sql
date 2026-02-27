{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_backfill_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_HYPEREVM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_HYPEREVM_SMALL', 'NEXTGEN_HYPEREVM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="HYPEREVM",
    group="hyperevm"
) }}

-- Bronze layer: Backfill events for HyperEVM (historical gap-fill)
-- Schema-aligned with bronze_hyperevm_events for seamless UNION in Silver
-- Backfill data is static (81M rows) - use incremental to load once and skip on subsequent runs
-- Only included on full refresh in Silver layer
-- Excludes known bad transactions from backfill (legacy filter)


with raw_backfill as (
    select * from {{ ref("raw_hyperevm_backfill_events") }}
    -- Exclude known bad transactions from backfill
    -- Reference: legacy fact_hyperevm_events.sql filtered_backfill CTE
    where transaction_hash not in (
        '0x0e9a896f0d466f2080c84a37242160ab09fb84677f6b42237bffc693109324c1',
        '0x52c08720d2812d2e43c93a6783b8799b5c7520cd84b7929b23a3afdc5af3de1d'
    )
    -- EXISTENCE-BASED INCREMENTAL FILTER (for static historical data)
    -- Pattern: Skip rows that already exist in target table
    -- Why not date filter? Backfill data is historical with scattered dates, not recent timestamps
    -- Reference: bronze_ethereum_genesis_transactions.sql uses same pattern
    {% if is_incremental() %}
        and (lower(transaction_hash), log_index) not in (
            select transaction_hash, event_index from {{ this }}
        )
    {% endif %}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'hyperevm'
        and is_current = true
)

select
    re.block_number::number(38,0) as block_number,
    re.block_timestamp::timestamp_ntz as block_timestamp,
    re.block_timestamp::date as block_date,
    lower(re.transaction_hash)::varchar(16777216) as transaction_hash,
    re.transaction_index::number(38,0) as transaction_index,
    re.log_index::number(38,0) as event_index,
    lower(re.contract_address)::varchar(16777216) as contract_address,
    -- Use SPLIT for consistency with bronze_hyperevm_events.sql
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
    re.id::varchar(16777216) as source_unique_id,  -- Goldsky internal ID (source system unique identifier)
    -- Backfill has no chain-specific event fields
    null::variant as additional_chain_metadata,
    'goldsky_backfill' as source_system,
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
from raw_backfill re
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
