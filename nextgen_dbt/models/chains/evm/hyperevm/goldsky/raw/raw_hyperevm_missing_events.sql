{{ config(
    alias="fact_missing_events",
    materialized="view",
    snowflake_warehouse='NEXTGEN_HYPEREVM_SMALL',
    database="RAW",
    schema="HYPEREVM",
    group="hyperevm"
) }}

-- RAW layer: Missing events for HyperEVM (manual gap-fill from JSON source)
-- Schema aligned with raw_hyperevm_events for seamless UNION in Silver
-- Missing data is static - use view materialization
-- Only included on full refresh in Silver layer
-- Reference: legacy fact_hyperevm_events.sql missing_events CTE


select
    null::varchar(16777216) as block_hash,  -- Not provided in missing_hyperevm_logs
    source_json:"block_number"::number(38,0) as block_number,
    source_json:"block_timestamp"::timestamp_ntz as block_timestamp,
    source_json:"contract_address"::varchar(16777216) as contract_address,
    source_json:"data"::varchar(16777216) as data,
    null::varchar(16777216) as id,  -- Not provided in missing_hyperevm_logs
    source_json:"event_index"::number(38,0) as log_index,  -- Legacy uses event_index, map to log_index
    -- Reconstruct topics as comma-separated string from array (to match Goldsky format)
    array_to_string(source_json:"topics"::array, ',')::varchar(16777216) as topics,
    -- Legacy missing logs have transaction_hash without 0x prefix, add it back
    '0x' || source_json:"transaction_hash"::varchar(16777216) as transaction_hash,
    source_json:"transaction_index"::number(38,0) as transaction_index,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("PROD_LANDING", "missing_hyperevm_logs") }}
qualify row_number() over (partition by transaction_hash, log_index order by source_json:"block_timestamp"::timestamp_ntz desc) = 1
