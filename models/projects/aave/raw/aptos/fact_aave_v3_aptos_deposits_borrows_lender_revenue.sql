{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_aptos_deposits_borrows_lender_revenue",
    )
}}

/*
Aave V3 Aptos deposits/borrows data
- Data from native Aptos scraper via DLT pipeline
- Price comes directly from Aave's on-chain oracle (price_in_market_reference_currency)
- Borrows calculated from scaled_debt * variable_borrow_index
- Supply = available_liquidity + borrows
*/

WITH raw_reserves AS (
    SELECT
        DATE_TRUNC('day', snapshot_timestamp)::date AS date,
        snapshot_timestamp,
        underlying_asset,
        symbol,
        decimals,
        available_liquidity_raw,
        total_scaled_variable_debt,
        -- Convert string indices back to numeric (stored as strings to avoid 64-bit overflow)
        TRY_TO_DECIMAL(variable_borrow_index, 38, 0) AS variable_borrow_index,
        TRY_TO_DECIMAL(liquidity_index, 38, 0) AS liquidity_index,
        TRY_TO_DECIMAL(variable_borrow_rate, 38, 0) AS variable_borrow_rate,
        TRY_TO_DECIMAL(liquidity_rate, 38, 0) AS liquidity_rate,
        price_in_market_reference_currency,
        ROW_NUMBER() OVER (
            PARTITION BY DATE_TRUNC('day', snapshot_timestamp), underlying_asset
            ORDER BY snapshot_timestamp DESC
        ) AS rn
    FROM {{ source('DLT_LANDING', 'raw_aave_aptos_tvl_by_reserve') }}
),

daily_reserves AS (
    SELECT *
    FROM raw_reserves
    WHERE rn = 1
),

-- Calculate daily rates by comparing to previous day's indices
daily_with_prev AS (
    SELECT
        *,
        LAG(variable_borrow_index) OVER (PARTITION BY underlying_asset ORDER BY date) AS prev_variable_borrow_index,
        LAG(liquidity_index) OVER (PARTITION BY underlying_asset ORDER BY date) AS prev_liquidity_index,
        LAG(date) OVER (PARTITION BY underlying_asset ORDER BY date) AS prev_date
    FROM daily_reserves
),

calculated AS (
    SELECT
        date,
        underlying_asset AS token_address,
        'aptos' AS chain,
        'AAVE V3' AS app,

        -- Price (1e18 precision -> USD)
        price_in_market_reference_currency::FLOAT / 1e18 AS underlying_token_price,

        -- Borrows: scaled_debt * variable_borrow_index / 1e27 / 10^decimals
        -- Use FLOAT to avoid overflow with large numbers
        (total_scaled_variable_debt::FLOAT * variable_borrow_index::FLOAT / 1e27) / POWER(10, decimals) AS borrows,

        -- Available liquidity
        available_liquidity_raw::FLOAT / POWER(10, decimals) AS available_liquidity,

        -- Supply = available + borrows
        (available_liquidity_raw::FLOAT / POWER(10, decimals))
            + ((total_scaled_variable_debt::FLOAT * variable_borrow_index::FLOAT / 1e27) / POWER(10, decimals)) AS supply,

        -- Daily rates (only if previous day exists and is consecutive)
        CASE
            WHEN prev_date = DATEADD(day, -1, date) AND prev_variable_borrow_index > 0
            THEN (variable_borrow_index::FLOAT / prev_variable_borrow_index::FLOAT) - 1
            ELSE 0
        END AS daily_borrow_rate,

        CASE
            WHEN prev_date = DATEADD(day, -1, date) AND prev_liquidity_index > 0
            THEN (liquidity_index::FLOAT / prev_liquidity_index::FLOAT) - 1
            ELSE 0
        END AS daily_liquidity_rate,

        -- Store raw values for fee calculations
        total_scaled_variable_debt,
        variable_borrow_index,
        liquidity_index
    FROM daily_with_prev
),

with_usd AS (
    SELECT
        date,
        token_address,
        chain,
        app,
        underlying_token_price,

        borrows,
        borrows * underlying_token_price AS borrows_usd,

        supply,
        supply * underlying_token_price AS supply_usd,

        -- Deposit revenue = supply * daily_liquidity_rate
        supply * daily_liquidity_rate AS deposit_revenue_nominal,
        supply * daily_liquidity_rate * underlying_token_price AS deposit_revenue,

        -- Variable borrow fees = borrows * daily_borrow_rate
        borrows * daily_borrow_rate AS variable_borrow_fees_nominal,
        borrows * daily_borrow_rate * underlying_token_price AS variable_borrow_fees,

        -- No stable borrows on Aptos
        0 AS stable_borrow_fees_nominal,
        0 AS stable_borrow_fees,

        -- Interest rate fees = variable + stable
        borrows * daily_borrow_rate AS interest_rate_fees_nominal,
        borrows * daily_borrow_rate * underlying_token_price AS interest_rate_fees,

        -- Reserve factor revenue (using 10% estimate - can be updated when we have actual reserve factor)
        borrows * daily_borrow_rate * 0.1 AS reserve_factor_revenue_nominal,
        borrows * daily_borrow_rate * underlying_token_price * 0.1 AS reserve_factor_revenue,

        daily_liquidity_rate,
        daily_borrow_rate,
        0 AS stable_borrow_rate,

        -- APYs
        POW(1 + daily_liquidity_rate, 365) - 1 AS liquidity_apy,
        POW(1 + daily_borrow_rate, 365) - 1 AS variable_borrow_apy,
        0 AS stable_borrow_apy
    FROM calculated
    WHERE underlying_token_price > 0  -- Filter out reserves without price
)

SELECT
    date,
    token_address,
    chain,
    app,
    AVG(underlying_token_price) AS underlying_token_price,
    SUM(borrows) AS borrows,
    SUM(borrows_usd) AS borrows_usd,
    SUM(supply) AS supply,
    SUM(supply_usd) AS supply_usd,
    SUM(deposit_revenue) AS deposit_revenue,
    SUM(deposit_revenue_nominal) AS deposit_revenue_nominal,
    SUM(variable_borrow_fees) AS variable_borrow_fees,
    SUM(variable_borrow_fees_nominal) AS variable_borrow_fees_nominal,
    SUM(stable_borrow_fees) AS stable_borrow_fees,
    SUM(stable_borrow_fees_nominal) AS stable_borrow_fees_nominal,
    SUM(interest_rate_fees_nominal) AS interest_rate_fees_nominal,
    SUM(interest_rate_fees) AS interest_rate_fees,
    SUM(reserve_factor_revenue_nominal) AS reserve_factor_revenue_nominal,
    SUM(reserve_factor_revenue) AS reserve_factor_revenue,
    AVG(daily_liquidity_rate) AS daily_liquidity_rate,
    AVG(daily_borrow_rate) AS daily_borrow_rate,
    AVG(stable_borrow_rate) AS stable_borrow_rate,
    AVG(liquidity_apy) AS liquidity_apy,
    AVG(variable_borrow_apy) AS variable_borrow_apy,
    AVG(stable_borrow_apy) AS stable_borrow_apy
FROM with_usd
GROUP BY date, token_address, chain, app
