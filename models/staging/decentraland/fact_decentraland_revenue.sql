{{
    config(
        materialized="table",
        snowflake_warehouse="DECENTRALAND",
    )
}}

WITH burns AS (
    SELECT 
       BLOCK_TIMESTAMP::date AS date,
       SUM(TRY_CAST(decoded_log:"value"::string AS FLOAT)) / 1e18 AS burned_mana
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }}
    WHERE LOWER(contract_address) = LOWER('0x0f5d2fb29fb7d3cfee444a200298f468908cc942')
      AND event_name = 'Burn'
      AND TRY_CAST(decoded_log:"value"::string AS FLOAT) / 1e18 < 500000
    GROUP BY 1
),
prices as (
    SELECT 
        Hour::date as date,
        AVG(price) as price
    FROM {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }}
    WHERE lower(token_address) = lower('0x0f5d2fb29fb7d3cfee444a200298f468908cc942')
    GROUP BY date
),
dao_xfer as (
    SELECT 
        block_timestamp::date as date,
        SUM(amount) as amount_native,
        SUM(amount_usd) as amount
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE lower(contract_address) = lower('0x0f5d2fb29fb7d3cfee444a200298f468908cc942')
    AND lower(to_address) = lower('0x9A6ebE7E2a7722F8200d0ffB63a1F6406A0d7dce')
    AND amount < 100000
    GROUP BY date
),
date_spine AS (
  SELECT date
  FROM {{ ref("dim_date_spine") }}
  WHERE date BETWEEN DATE '2017-08-01' AND TO_DATE(SYSDATE())
)
SELECT 
    d.date,
    b.burned_mana,
    SUM(b.burned_mana) OVER (
        ORDER BY d.date 
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS cumulative_burned_mana,
    b.burned_mana * p.price as amount_usd,
    coalesce(dx.amount, 0) + coalesce((b.burned_mana * p.price),0) as revenue
FROM date_spine d
LEFT JOIN burns b ON d.date = b.date
LEFT JOIN prices p ON d.date = p.date
LEFT JOIN dao_xfer dx ON d.date = dx.date
ORDER BY d.date