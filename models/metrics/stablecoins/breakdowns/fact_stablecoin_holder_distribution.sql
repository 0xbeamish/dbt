{{
    config(
        materialized="incremental",
        unique_key=["date", "symbol"],
        snowflake_warehouse="STABLECOIN_V2_LG"
    )
}}

WITH address_balances AS (
    -- Aggregate to address level first (source may have multiple rows per address)
    SELECT
        DATE,
        SYMBOL,
        ADDRESS,
        SUM(STABLECOIN_SUPPLY) AS balance
    FROM {{ ref("agg_daily_stablecoin_breakdown_with_labels") }}
    WHERE symbol IN ('USDC', 'USDT', 'PYUSD', 'USDG', 'FDUSD', 'AUSD', 'USDP', 'USD1', 'USDtb')
        AND date > '2025-01-01'
    {% if is_incremental() %}
        AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY DATE, SYMBOL, ADDRESS
    HAVING SUM(STABLECOIN_SUPPLY) > 100
),
top_10 AS (
    -- Filter to top 10 holders per date/symbol and sum their balances
    SELECT
        DATE,
        SYMBOL,
        SUM(balance) AS top_10_balance
    FROM (
        SELECT DATE, SYMBOL, balance
        FROM address_balances
        QUALIFY RANK() OVER (PARTITION BY DATE, SYMBOL ORDER BY balance DESC) <= 10
    )
    GROUP BY DATE, SYMBOL
),
totals AS (
    -- Sum all balances for total supply
    SELECT
        DATE,
        SYMBOL,
        SUM(balance) AS total_balance
    FROM address_balances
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
