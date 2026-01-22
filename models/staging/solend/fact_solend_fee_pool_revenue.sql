{{
    config(
        materialized="incremental",
        unique_key=["date", "address", "contract_address"],
        incremental_strategy="merge",
        snowflake_warehouse="SOLEND",
    )
}}

-- Calculate daily revenue from fee pool balance increases
-- Fee pools accumulate protocol revenue over time
-- We only count positive day-over-day changes (balance increases)

-- This is attributed as revenue because it the portion of the gross interest that is kept by the protocol. It also includes the portion of liquidations, flashloans and other
-- fees that are kept by the protocol. See the code here https://github.com/solendprotocol/solana-program-library/blob/mainnet/token-lending/program/src/processor.rs

WITH fee_balances AS (
    SELECT
        date,
        address,
        contract_address,
        balance,
        balance_native,
        symbol,
        type,
        chain
    FROM {{ ref("fact_solend_fee_pool_balances") }}
    WHERE balance IS NOT NULL
    {% if is_incremental() %}
      AND date >= (SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }})
    {% endif %}
),

-- Calculate day-over-day change in balance
balance_changes AS (
    SELECT
        date,
        address,
        contract_address,
        symbol,
        balance,
        balance_native,
        LAG(balance) OVER (PARTITION BY address, contract_address ORDER BY date) AS prev_balance,
        balance - LAG(balance) OVER (PARTITION BY address, contract_address ORDER BY date) AS balance_change,
        type,
        chain
    FROM fee_balances
)

SELECT
    date,
    address,
    contract_address,
    symbol,
    balance_native,
    balance AS current_balance,
    prev_balance,
    balance_change,
    -- Only count positive changes as revenue (balance increases)
    CASE
        WHEN balance_change > 0 THEN balance_change
        ELSE 0
    END AS daily_revenue,
    type,
    chain
FROM balance_changes
WHERE prev_balance IS NOT NULL  -- Skip first date per address (no previous balance)
{% if is_incremental() %}
  AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
ORDER BY date DESC
