{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT
    block_timestamp,
    tx_hash,
    to_address as usr,
    raw_amount_precise as wad
FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
where from_address = '0x0000000000000000000000000000000000000000'
and lower(contract_address) = lower('0x6B175474E89094C44Da98b954EedeAC495271d0F')
