{{ config(
    alias="genesis_usdt_transfers",
    materialized="table",
    database="RAW",
    schema="OPTIMISM",
    group="optimism",
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL'
) }}

-- RAW layer: Genesis USDT balances from Optimism regenesis event
-- Only extraction and type casting - no transformations
-- Source: Landing table with JSON array of {address, balance} objects
--
-- USDT Contract: 0x94b008aa00579c1307b0ef2c499ad98a8ce58e58 (6 decimals)
-- Genesis Date: 2021-11-11

SELECT
    value:balance::number(38, 0) AS balance_raw
    , value:address::string AS to_address
FROM
    {{ source('OPTIMISM_GENESIS_LANDING', 'raw_optimism_genesis_usdt_stablecoin_balances') }}
, LATERAL flatten(input => parse_json(source_json))
WHERE extraction_date = (
    SELECT max(extraction_date)
    FROM
        {{ source('OPTIMISM_GENESIS_LANDING', 'raw_optimism_genesis_usdt_stablecoin_balances') }}
)
AND value:balance::number(38, 0) > 0  -- Only non-zero balances
