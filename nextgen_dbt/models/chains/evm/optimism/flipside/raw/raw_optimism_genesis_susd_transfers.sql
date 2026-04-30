{{ config(
    alias="genesis_susd_transfers",
    materialized="table",
    database="RAW",
    schema="OPTIMISM",
    group="optimism",
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL'
) }}

-- RAW layer: Genesis sUSD balances from Optimism regenesis event
-- Only extraction and type casting - no transformations
-- Source: Landing table with JSON array of {address, balance} objects
--
-- sUSD Contract: 0x8c6f28f2f1a3c87f0f938b96d27520d9751ec8d9 (18 decimals)
-- Genesis Date: 2021-11-11

SELECT
    value:balance::number(38, 0) AS balance_raw
    , value:address::string AS to_address
FROM
    {{ source('OPTIMISM_GENESIS_LANDING', 'raw_optimism_genesis_s_usd_stablecoin_balances') }}
, LATERAL flatten(input => parse_json(source_json))
WHERE extraction_date = (
    SELECT max(extraction_date)
    FROM
        {{ source('OPTIMISM_GENESIS_LANDING', 'raw_optimism_genesis_s_usd_stablecoin_balances') }}
)
AND value:balance::number(38, 0) > 0  -- Only non-zero balances
