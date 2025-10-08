{{
    config(
        materialized="incremental",
        unique_key=["date", "symbol"],
        incremental_predicates = [
            "DBT_INTERNAL_DEST.date >= dateadd(day, -5, sysdate())"
        ],
        snowflake_warehouse="STABLECOIN_V2_LG"
    )
}}

WITH ranked_balances AS (
    SELECT
        DATE,
        SYMBOL,
        ADDRESS,
        STABLECOIN_SUPPLY AS balance
    FROM {{ ref("agg_daily_stablecoin_balances") }}
    where symbol IN ('USDC', 'USDT', 'PYUSD', 'USDG', 'FDUSD', 'AUSD', 'USDP', 'USD1', 'USDtb') and date > '2025-01-01' and STABLECOIN_SUPPLY > 100
    {% if is_incremental() %}
        where date >= (select DATEADD('day', -3, max(date)) from {{ this }})
    {% endif %}
    QUALIFY RANK() OVER (PARTITION BY DATE, SYMBOL ORDER BY STABLECOIN_SUPPLY DESC) <= 10
),
top_10 AS (
    SELECT
        DATE,
        SYMBOL,
        SUM(balance) AS top_10_balance
    FROM ranked_balances
    GROUP BY DATE, SYMBOL
),
totals AS (
    SELECT
        DATE,
        SYMBOL,
        SUM(STABLECOIN_SUPPLY) AS total_balance
    FROM {{ ref("agg_daily_stablecoin_balances") }}
    where symbol IN ('USDC', 'USDT', 'PYUSD', 'USDG', 'FDUSD', 'AUSD', 'USDP', 'USD1', 'USDtb') and date > '2025-01-01'
    {% if is_incremental() %}
        where date >= (select DATEADD('day', -3, max(date)) from {{ this }})
    {% endif %}
    GROUP BY DATE, SYMBOL
)
SELECT
    t.DATE,
    t.SYMBOL,
    x.top_10_balance,
    t.total_balance,
    (x.top_10_balance / t.total_balance) AS pct_held_by_top_10
FROM totals t
JOIN top_10 x
    ON t.DATE = x.DATE
   AND t.SYMBOL = x.SYMBOL