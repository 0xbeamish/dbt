{{ config(
    materialized='table',
    snowflake_warehouse='JUPITER',
) }}

WITH daily_snapshots AS (
    -- Get last balance of each day for each wallet
    SELECT 
        date,
        owner,
        balance,
        balance_change,
        ROW_NUMBER() OVER (PARTITION BY date, owner ORDER BY block_timestamp DESC) as rn
    FROM {{ ref('fact_jupiter_supply_token_balances_filtered') }}
    {% if is_incremental() %}
        WHERE date > (SELECT MAX(date) FROM {{ this }})
    {% endif %}
),
last_balances AS (
    SELECT date, owner, balance
    FROM daily_snapshots
    WHERE rn = 1
),
daily_burns AS (
    -- Sum negative balance changes for burn address
    SELECT
        block_timestamp::date as date,
        burns_native as daily_burn,
        SUM(burns_native) OVER (ORDER BY date) as cumulative_burn
    FROM {{ ref('fact_jupiter_burns') }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY block_timestamp::date ORDER BY block_timestamp DESC, index DESC, inner_index DESC) = 1 -- Last burn for each day
),
metrics AS (
    SELECT
        COALESCE(l.date, b.date) as date,
        COALESCE(b.daily_burn, 0) as burn,
        MAX(cumulative_burn) as cum_burn,
        MAX(CASE WHEN owner = '8gMBNeKwXaoNi9bhbVUWFt4Uc5aobL9PeYMXfYDMePE2' THEN balance END) as intermediate_burn_balance,
        MAX(CASE WHEN owner = '6tZT9AUcQn4iHMH79YZEXSy55kDLQ4VbA3PMtfLVNsFX' THEN balance END) as buyback,
        MAX(CASE WHEN owner = 'EXJHiMkj6NRFDfhWBMKccHNwdSpCT7tdvQeRf87yHm6T' THEN balance END) as foundation_cold,
        MAX(CASE WHEN owner = 'FVhQ3QHvXudWSdGix2sdcG47YmrmUxRhf3KCBmiKfekf' THEN balance END) as foundation_hot,
        MAX(CASE WHEN owner = '61aq585V8cR2sZBeawJFt2NPqmN7zDi1sws4KLs5xHXV' THEN balance END) as team_cold,
        MAX(CASE WHEN owner = 'CbU4oSFCk8SVgW23NLvb5BwctvWcZZHfxRD6HudP8gAo' THEN balance END) as team_hot,
        MAX(CASE WHEN owner = 'Any5gL74oUQy9Psb3goym9STaYMau4CMrTkryS37T7iz' THEN balance END) as team_hot_balance_2,
        MAX(CASE WHEN owner = 'CPZmKkAhD2wv1Z21EUZvdH8ZeSD13geAnSfyVBwcW8XK' THEN balance END) as jup_dao
    FROM last_balances l
    FULL OUTER JOIN daily_burns b ON l.date = b.date
    GROUP BY 1, 2
)
-- Join with date spine to ensure all dates are present
, sparse as(
    SELECT
        ds.date,
        COALESCE(m.burn, 0) as burn,
        m.cum_burn,
        m.intermediate_burn_balance,
        m.buyback,
        m.foundation_cold,
        m.foundation_hot,
        m.team_cold,
        m.team_hot,
        m.team_hot_balance_2,
        m.jup_dao
    FROM {{ ref('dim_date_spine') }} ds
    LEFT JOIN metrics m ON ds.date = m.date
    WHERE ds.date >= '2024-01-26'
    AND ds.date <= to_date(sysdate())
)
SELECT
    date,
    COALESCE(cum_burn,
        LAST_VALUE(cum_burn) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as cum_burn,
    COALESCE(intermediate_burn_balance,
        LAST_VALUE(intermediate_burn_balance) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as intermediate_burn_balance,
    COALESCE(buyback,
        LAST_VALUE(buyback) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as buyback,
    COALESCE(foundation_cold,
        LAST_VALUE(foundation_cold) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as foundation_cold,
    COALESCE(foundation_hot,
        LAST_VALUE(foundation_hot) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as foundation_hot,
    COALESCE(team_cold,
        LAST_VALUE(team_cold) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as team_cold,
    COALESCE(team_hot,
        LAST_VALUE(team_hot) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as team_hot,
    COALESCE(team_hot_balance_2,
        LAST_VALUE(team_hot_balance_2) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as team_hot_balance_2,
    COALESCE(jup_dao,
        LAST_VALUE(jup_dao) IGNORE NULLS OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) as jup_dao
FROM sparse