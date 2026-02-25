{{ config(
    alias="fact_epoch_reward_events",
    materialized="table",
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    database="RAW",
    schema="CELO",
    group="celo"
) }}

-- RAW layer: Celo epoch validator reward events (synthetic events)
-- These are PoS validator rewards absent from standard block logs
-- Stopped at block 31,056,500 (Celo L2 migration, March 2025)
-- Materialized as table: requires aggregation (max_by) + lateral flatten
--
-- RAW layer rules:
-- - Type casting only from source JSON
-- - No renames, no transforms, no joins
-- - block_timestamp NOT included here (deferred to Bronze via blocks join)
--
-- Logic (from legacy fact_celo_epoch_reward_events.sql):
-- 1. max_by(source_json, extraction_date) per epoch_blocks (dedup to latest extraction)
-- 2. LATERAL FLATTEN to unpack log entries
-- 3. Filter: WHERE block_hash = transaction_hash (epoch reward invariant)


with latest_data as (
    select
        epoch_blocks as block_number,
        max_by(source_json, extraction_date) as latest_data
    from {{ source("PROD_LANDING", "raw_celo_epoch_rewards") }}
    group by block_number
),

unpacked_data as (
    select
        t1.block_number,
        value:"blockHash"::varchar(16777216) as block_hash,
        value:"transactionHash"::varchar(16777216) as transaction_hash,
        value:"address"::varchar(16777216) as contract_address,
        value:"data"::varchar(16777216) as data,
        value:"topics"::variant as topics,
        PC_DBT_DB.PROD.HEX_TO_INT(value:"logIndex"::string)::number(38,0) as log_index,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from latest_data t1, lateral flatten(input => latest_data:"logs")
)

select *
from unpacked_data
where block_hash = transaction_hash
