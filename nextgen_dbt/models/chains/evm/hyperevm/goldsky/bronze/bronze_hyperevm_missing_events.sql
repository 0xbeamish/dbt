{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_missing_events",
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

-- Bronze layer: Missing events for HyperEVM (manual gap-fill)
-- Schema-aligned with bronze_hyperevm_events for seamless UNION in Silver
-- Missing data is static (133K rows) - use incremental to load once and skip on subsequent runs
-- Only included on full refresh in Silver layer


with raw_missing as (
    select * from {{ ref("raw_hyperevm_missing_events") }}
    -- EXISTENCE-BASED INCREMENTAL FILTER (for static historical data)
    -- Pattern: Skip rows that already exist in target table
    -- Why not date filter? Missing data is historical with scattered dates, not recent timestamps
    -- Reference: bronze_ethereum_genesis_transactions.sql uses same pattern
    {% if is_incremental() %}
        where (lower(transaction_hash), log_index) not in (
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
    -- Missing logs don't have Goldsky IDs — derive synthetic ID from transaction_hash + log_index
    md5(concat(lower(re.transaction_hash), '|', re.log_index::varchar))::varchar(16777216) as source_unique_id,
    -- Missing logs have no chain-specific event fields
    null::variant as additional_chain_metadata,
    'missing_logs' as source_system,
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
from raw_missing re
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
