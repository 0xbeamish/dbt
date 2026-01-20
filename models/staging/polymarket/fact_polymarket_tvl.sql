{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="POLYMARKET"
    )
}}

/*
Polymarket TVL (Polygon)
Methodology: Sum of USDC balances in Polymarket's conditional tokens contracts
- Contract 1: 0x4D97DCd97eC945f40cF65F87097ACe5EA0476045
- Contract 2: 0x3A3BD7bb9528E159577F7C2e685CC81A765002E2
- Token: USDC (0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174, 6 decimals)

This matches DeFiLlama's methodology:
"TVL is the total quantity of USDC held in the conditional tokens contract as well as
USDC collateral submitted to every polymarket markets ever opened"
*/

{% set lookback_days = 7 %}

WITH polymarket_contracts AS (
    SELECT contract_address FROM (VALUES
        ('0x4d97dcd97ec945f40cf65f87097ace5ea0476045'),
        ('0x3a3bd7bb9528e159577f7c2e685cc81a765002e2')
    ) AS t(contract_address)
),

usdc_address AS (
    SELECT '0x2791bca1f2de4661ed88a30c99a7a9449aa84174' AS token_address
),

{% if is_incremental() %}
-- Get last known TVL and date from existing table
last_state AS (
    SELECT MAX(date) AS last_date, MAX(tvl) AS last_tvl
    FROM {{ this }}
),

-- Get transfers only for recent dates (lookback for safety)
transfers AS (
    SELECT
        DATE(block_timestamp) AS date,
        LOWER(to_address) AS contract_address,
        amount AS amount
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
    WHERE LOWER(contract_address) = (SELECT token_address FROM usdc_address)
        AND LOWER(to_address) IN (SELECT contract_address FROM polymarket_contracts)
        AND DATE(block_timestamp) >= (SELECT DATEADD(day, -{{ lookback_days }}, last_date) FROM last_state)

    UNION ALL

    SELECT
        DATE(block_timestamp) AS date,
        LOWER(from_address) AS contract_address,
        -amount AS amount
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
    WHERE LOWER(contract_address) = (SELECT token_address FROM usdc_address)
        AND LOWER(from_address) IN (SELECT contract_address FROM polymarket_contracts)
        AND DATE(block_timestamp) >= (SELECT DATEADD(day, -{{ lookback_days }}, last_date) FROM last_state)
),
{% else %}
-- Full refresh: get all transfers
transfers AS (
    SELECT
        DATE(block_timestamp) AS date,
        LOWER(to_address) AS contract_address,
        amount AS amount
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
    WHERE LOWER(contract_address) = (SELECT token_address FROM usdc_address)
        AND LOWER(to_address) IN (SELECT contract_address FROM polymarket_contracts)

    UNION ALL

    SELECT
        DATE(block_timestamp) AS date,
        LOWER(from_address) AS contract_address,
        -amount AS amount
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
    WHERE LOWER(contract_address) = (SELECT token_address FROM usdc_address)
        AND LOWER(from_address) IN (SELECT contract_address FROM polymarket_contracts)
),
{% endif %}

-- Aggregate daily net flows per contract
daily_flows AS (
    SELECT
        date,
        contract_address,
        SUM(amount) AS net_flow
    FROM transfers
    GROUP BY 1, 2
),

-- Calculate cumulative balance per contract
cumulative_balances AS (
    SELECT
        date,
        contract_address,
        SUM(net_flow) OVER (PARTITION BY contract_address ORDER BY date) AS balance
    FROM daily_flows
),

-- Get the latest balance for each contract on each date (forward fill)
latest_balance_dates AS (
    SELECT
        date,
        contract_address,
        balance,
        LEAD(date, 1, CURRENT_DATE()) OVER (PARTITION BY contract_address ORDER BY date) AS next_date
    FROM cumulative_balances
),

-- Generate date spine
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date >= '2020-01-01' AND date < CURRENT_DATE()
    {% if is_incremental() %}
        AND date >= (SELECT DATEADD(day, -{{ lookback_days }}, last_date) FROM last_state)
    {% endif %}
),

-- Forward fill balances to all dates
daily_balances AS (
    SELECT
        ds.date,
        lb.contract_address,
        lb.balance
    FROM date_spine ds
    JOIN latest_balance_dates lb
        ON ds.date >= lb.date AND ds.date < lb.next_date
),

-- Sum balances across both contracts
total_tvl AS (
    SELECT
        date,
        SUM(balance) AS tvl
    FROM daily_balances
    GROUP BY 1
)

SELECT
    date,
    tvl
FROM total_tvl
WHERE tvl > 0
ORDER BY date
