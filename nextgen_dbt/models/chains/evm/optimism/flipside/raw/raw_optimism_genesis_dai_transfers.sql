{{ config(
    alias="genesis_dai_transfers",
    materialized="table",
    database="RAW",
    schema="OPTIMISM",
    group="optimism",
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL'
) }}

-- RAW layer: Genesis DAI balances from Optimism regenesis event
-- Only extraction and type casting - no transformations
-- Source: Landing table with JSON array of {address, balance} objects
--
-- DAI Contract: 0xda10009cbd5d07dd0cecc66161fc93d7c9000da1 (18 decimals)
-- Genesis Date: 2021-11-11

SELECT
    value:balance::number(38, 0) AS balance_raw
    , value:address::string AS to_address
FROM
    {{ source('OPTIMISM_GENESIS_LANDING', 'raw_optimism_genesis_dai_stablecoin_balances') }}
, LATERAL flatten(input => parse_json(source_json))
WHERE extraction_date = (
    SELECT max(extraction_date)
    FROM
        {{ source('OPTIMISM_GENESIS_LANDING', 'raw_optimism_genesis_dai_stablecoin_balances') }}
)
AND value:balance::number(38, 0) > 0  -- Only non-zero balances
