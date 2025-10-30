{{ 
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD"
    )
}}
WITH 
date_token_price_spine AS (
    SELECT 
        ds.date,
        ta.token,
        ta.token_address,
        ta.category,
        e.close AS price 
    FROM {{ref("dim_date_spine")}} ds
    CROSS JOIN {{ref("dim_robinhood_token_addresses")}} ta
    LEFT JOIN {{ref("fact_equities_price")}} e 
        ON ds.date = e.date 
        AND LOWER(ta.token) = LOWER(e.ticker)
    WHERE ds.date >= '2025-05-13'
      AND ds.date < TO_DATE(SYSDATE())
),

mints_burns AS (
    SELECT 
        dtps.date,
        dtps.token,
        dtps.category,
        dtps.price,
        SUM(
            CASE 
                WHEN LOWER(ez.from_address) = '0x0000000000000000000000000000000000000000' 
                THEN ez.raw_amount_precise / POWER(10, 18) 
                ELSE 0 
            END
        ) AS mints_native,
        SUM(
            CASE 
                WHEN LOWER(ez.to_address) = '0x0000000000000000000000000000000000000000' 
                THEN ez.raw_amount_precise / POWER(10, 18) 
                ELSE 0 
            END
        ) AS burns_native
    FROM date_token_price_spine dtps
    LEFT JOIN {{source("ARBITRUM_FLIPSIDE", "ez_token_transfers")}} ez 
        ON DATE(ez.block_timestamp) = dtps.date
        AND LOWER(ez.contract_address) = LOWER(dtps.token_address)
    GROUP BY 1, 2, 3, 4
),

cumulative_calc AS (
    SELECT
        date,
        token,
        category,
        price,
        mints_native,
        burns_native,
        SUM(mints_native - burns_native) OVER (PARTITION BY token ORDER BY date) AS net_shares_tokenized
    FROM mints_burns
),

market_cap_raw AS (
    SELECT
        date,
        token,
        category,
        price,
        mints_native,
        burns_native,
        net_shares_tokenized,
        CASE 
            WHEN price IS NOT NULL THEN net_shares_tokenized * price 
            ELSE NULL 
        END AS tokenized_market_cap_raw
    FROM cumulative_calc
),

-- Forward-fill tokenized_market_cap when price is NULL
market_cap_ff AS (
    SELECT
        date,
        token,
        category,
        price,
        mints_native,
        burns_native,
        net_shares_tokenized,
        LAST_VALUE(tokenized_market_cap_raw IGNORE NULLS) OVER (
            PARTITION BY token ORDER BY date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS tokenized_market_cap
    FROM market_cap_raw
)

SELECT
    date,
    token,
    category,
    price,
    mints_native,
    burns_native,
    net_shares_tokenized,
    tokenized_market_cap,
    COALESCE(
        tokenized_market_cap
        - LAG(tokenized_market_cap) OVER (PARTITION BY token ORDER BY date),
        0
    ) AS tokenized_market_cap_net_change
FROM market_cap_ff