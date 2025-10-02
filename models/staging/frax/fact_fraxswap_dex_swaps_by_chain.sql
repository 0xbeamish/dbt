{{config(materialized="table",snowflake_warehouse="FRAX")}}

WITH 
    max_extraction AS (
        SELECT MAX(extraction_date) AS max_date
        FROM {{ source("PROD_LANDING", "raw_fraxswap_daily_trading_metrics_by_chain") }}
    )
    , extracted_data AS (
        SELECT
            value:date::date AS date,
            value:chainUid::number AS chain_id,
            value:chain::string AS chain,
            value:addVolumeUsdAmount::number AS add_volume_usd,
            value:feeUsdAmount::number AS fee_usd,
            value:intervalTimestamp::number AS interval_timestamp,
            value:liquidityTransactionCount::number AS liquidity_transaction_count,
            value:liquidityUsdAmount::number AS liquidity_usd,
            value:removeVolumeUsdAmount::number AS remove_volume_usd,
            value:swapTransactionCount::number AS swap_transaction_count,
            value:swapVolumeUsdAmount::number AS swap_volume_usd
        FROM
            {{ source("PROD_LANDING", "raw_fraxswap_daily_trading_metrics_by_chain") }},
            lateral flatten(input => parse_json(source_json))
        WHERE extraction_date = (SELECT max_date FROM max_extraction)
    )
SELECT
    date
    , chain
    , swap_volume_usd AS spot_volume
    , fee_usd AS spot_fees
    , swap_transaction_count AS spot_txns
from extracted_data