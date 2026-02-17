{{
    config(
        materialized="incremental",
        snowflake_warehouse="MOVEMENT",
        enabled=False,
    )
}}

SELECT
    block_timestamp::date as date
    , count(distinct tx_hash) as txns
    , count(distinct sender) as dau
    , sum(gas_used * gas_unit_price / 1e8) as gas_native
    , sum(gas_used * gas_unit_price / 1e8 * p.shifted_token_price_usd) as gas
FROM {{ source("MOVEMENT_FLIPSIDE_OSS", "fact_transactions") }}
LEFT JOIN {{ ref('fact_coingecko_token_date_adjusted_gold') }} p ON p.date = date_trunc('day', block_timestamp)
WHERE
    1=1
    AND p.coingecko_id = 'movement'
{% if is_incremental() %}
    AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
GROUP BY 1
