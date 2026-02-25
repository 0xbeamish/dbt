{{ config(
    alias="fact_genesis_transactions",
    materialized="view",
    snowflake_warehouse="NEXTGEN_ETHEREUM_SMALL",
    database="RAW",
    schema="ETHEREUM",
    group="ethereum"
) }}

-- RAW layer: Unpack parquet source for genesis native ETH transfers
-- Only unpacking allowed - no renames or transformations
-- These are initial ETH allocations on launch day (July 29, 2015), not transaction metadata
-- Test mode: Uses LIMIT instead of date filtering (all genesis transactions are from 2015-07-29)
--            Use --vars '{"test_mode": true}' for default limit (10000 rows)
--            Or override with --vars '{"test_mode": true, "test_limit": 1000}'

-- Column order matches Goldsky parquet source schema exactly
-- RAW layer: 1:1 copy of source - no renames or column additions
select
    parquet_raw:block_number::integer as block_number,
    parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
    parquet_raw:from_address::string as from_address,
    parquet_raw:to_address::string as to_address,
    parquet_raw:value::integer as value,
    parquet_raw:gas_limit::integer as gas_limit,
    parquet_raw:gas_price::integer as gas_price,
    parquet_raw:gas_used::integer as gas_used,
    parquet_raw:nonce::integer as nonce,
    parquet_raw:transaction_index::integer as transaction_index,
    parquet_raw:tx_hash::string as tx_hash
from {{ source("PROD_LANDING", "raw_ethereum_genesis_transactions_parquet") }}
{% if var("test_mode", false) %}
    limit {{ var("test_limit", 10000) }}
{% endif %}

