{{
    config(
        materialized="table",
        snowflake_warehouse="INJECTIVE",
    )
}}


WITH mints AS (
    SELECT 
        Date,
        Mints
    FROM {{ ref("fact_injective_mints_silver") }}
),
outflows AS (
    SELECT 
        Date, 
        OUTFLOWS
    FROM {{ ref("fact_injective_unlocks") }}
),
revenue AS (
    SELECT 
        Date,
        revenue_native
    FROM {{ ref("fact_injective_revenue_silver") }}
),
combined AS (
    SELECT 
        COALESCE(m.date, o.date, r.date) AS date,
        COALESCE(m.mints, 0) AS mints,
        COALESCE(o.outflows, 0) AS outflows,
        COALESCE(r.revenue_native, 0) AS revenue_native
    FROM mints m
    FULL OUTER JOIN outflows o ON m.date = o.date
    FULL OUTER JOIN revenue r ON COALESCE(m.date, o.date) = r.date
),
date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2020-10-20' AND date <= to_date(sysdate())
),
cumulative_supply AS (
    SELECT 
        date,
        mints,
        outflows,
        revenue_native,
        SUM(mints + outflows - revenue_native) OVER (ORDER BY date) - 500002 AS circulating_supply
    FROM combined
),

cumulative_mints AS (
    SELECT 
        d.date,
        SUM(m.mints) OVER (ORDER BY d.date) AS cumulative_mints
    FROM date_spine d
    LEFT JOIN mints m on d.date = m.date
),

cumulative_burns AS (
    SELECT 
        d.date,
        SUM(r.revenue_native) OVER (ORDER BY d.date) AS cumulative_burns
    FROM date_spine d
    LEFT JOIN revenue r on d.date = r.date
),
foundation_balance_raw AS (
    SELECT 
        block_timestamp::date AS date,
        MAX(balance / 1e18) AS foundation_balance
    FROM {{ source("ETHEREUM_FLIPSIDE", "fact_token_balances") }}
    WHERE 
        lower(user_address) = lower('0x7E233EAfC76243474369bd080238fD6EB36A73CE')
        AND lower(contract_address) = lower('0xe28b3B32B6c345A34Ff64674606124Dd5Aceca30')
    GROUP BY block_timestamp::date
),
foundation_balance_filled AS (
    SELECT 
        d.date,
        LAST_VALUE(f.foundation_balance IGNORE NULLS) OVER (
            ORDER BY d.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS foundation_wallet_balance
    FROM date_spine d
    LEFT JOIN foundation_balance_raw f ON d.date = f.date
),
vesting_data AS (
    SELECT 
        date,
        SUM(outflows) AS daily_unlocks,
        SUM(SUM(outflows)) OVER (ORDER BY date) AS cumulative_unlocks
    FROM {{ ref("fact_injective_unlocks") }}
    GROUP BY date
)
SELECT 
    d.date,
    cs.revenue_native AS burned_inj,
    COALESCE(cm.cumulative_mints, 0) AS cumulative_mints,
    COALESCE(cb.cumulative_burns, 0) as cumulative_burns,
    100000000 + COALESCE(cm.cumulative_mints, 0) - COALESCE(cb.cumulative_burns, 0) AS total_supply,
    COALESCE(fbf.foundation_wallet_balance, 0) AS foundation_wallet_total,
    GREATEST(COALESCE(fbf.foundation_wallet_balance, 0) - 44670000, 0) AS foundation_balance_actual,
 100000000 + COALESCE(cm.cumulative_mints, 0) - GREATEST(COALESCE(fbf.foundation_wallet_balance, 0) - 44670000, 0)
    - COALESCE(cb.cumulative_burns, 0)  AS issued_supply,
    LAST_VALUE(cs.circulating_supply IGNORE NULLS) OVER (
            ORDER BY d.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS circulating_supply
FROM date_spine d
LEFT JOIN cumulative_supply cs on d.date = cs.date
LEFT JOIN cumulative_mints cm ON d.date = cm.date
LEFT JOIN foundation_balance_filled fbf ON d.date = fbf.date
LEFT JOIN vesting_data v ON d.date = v.date
LEFT JOIN cumulative_burns cb on d.date = cb.date
ORDER BY d.date