{{
    config(
        materialized="table",
        snowflake_warehouse="JUPITER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT
    block_timestamp,
    tx_id as tx_hash,
    chain,
    app,
    symbol,
    price,
    mint as token_address
FROM {{ ref('fact_jupiter_perps_txs') }} t
LEFT JOIN {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_asset_metadata') }} m ON m.token_address = t.mint