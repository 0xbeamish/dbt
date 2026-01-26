{{
    config(
        materialized="incremental",
        snowflake_warehouse="JUSTLEND",
        unique_key=["date", "underlying_token"],
        incremental_strategy="merge"
    )
}}

WITH rpc_data AS (
    SELECT
        date,
        chain,
        app AS protocol,
        underlying_token,
        underlying_token_price,
        stable_borrows,
        variable_borrows,
        borrows,
        borrows_usd,
        supply,
        supply_usd,
        'rpc' AS data_source
    FROM {{ ref('raw_justlend_tron_rpc_data') }}
),

defillama_data AS (
    SELECT
        date,
        chain,
        protocol,
        underlying_token,
        underlying_token_price,
        stable_borrows,
        variable_borrows,
        borrows,
        borrows_usd,
        supply,
        supply_usd,
        data_source
    FROM {{ ref('raw_justlend_defillama_backfill') }}
),

-- Union RPC and DeFiLlama data, preferring RPC for overlapping dates
combined AS (
    SELECT * FROM rpc_data
    UNION ALL
    SELECT * FROM defillama_data
    WHERE date NOT IN (SELECT DISTINCT date FROM rpc_data)
),

aggregated AS (
    SELECT
        date,
        chain,
        protocol,
        underlying_token,
        AVG(underlying_token_price) AS underlying_token_price,
        SUM(stable_borrows) AS stable_borrows,
        SUM(variable_borrows) AS variable_borrows,
        SUM(borrows) AS borrows,
        SUM(borrows_usd) AS borrows_usd,
        SUM(supply) AS supply,
        SUM(supply_usd) AS supply_usd,
        MAX(data_source) AS data_source
    FROM combined
    GROUP BY
        date,
        chain,
        protocol,
        underlying_token
),

-- Forward fill: only fill dates that are completely missing from the API
-- Don't create full timelines for tokens that stopped being used
actual_dates AS (
    SELECT DISTINCT date
    FROM aggregated
),

date_spine AS (
    SELECT DATEADD(day, ROW_NUMBER() OVER (ORDER BY seq4()) - 1, (SELECT MIN(date) FROM aggregated)) as date
    FROM TABLE(GENERATOR(ROWCOUNT => 10000))
    QUALIFY date <= (SELECT MAX(date) FROM aggregated)
),

missing_dates AS (
    SELECT d.date
    FROM date_spine d
    LEFT JOIN actual_dates a ON d.date = a.date
    WHERE a.date IS NULL
),

-- For each missing date, find the most recent actual date to carry forward from
carry_forward_dates AS (
    SELECT
        m.date as missing_date,
        MAX(a.date) as carry_forward_from_date
    FROM missing_dates m
    CROSS JOIN actual_dates a
    WHERE a.date < m.date
    GROUP BY m.date
),

-- Copy all token data from the carry_forward date to the missing date
filled_data AS (
    SELECT
        c.missing_date as date,
        a.chain,
        a.protocol,
        a.underlying_token,
        a.underlying_token_price,
        a.stable_borrows,
        a.variable_borrows,
        a.borrows,
        a.borrows_usd,
        a.supply,
        a.supply_usd,
        a.data_source
    FROM carry_forward_dates c
    JOIN aggregated a ON c.carry_forward_from_date = a.date
),

-- Combine actual data with filled data
combined_with_filled AS (
    SELECT * FROM aggregated
    UNION ALL
    SELECT * FROM filled_data
)

SELECT
    date,
    chain,
    protocol,
    underlying_token,
    underlying_token_price,
    stable_borrows,
    variable_borrows,
    borrows,
    borrows_usd,
    supply,
    supply_usd,
    supply_usd AS tvl_usd,
    CASE WHEN supply_usd > 0 THEN (borrows_usd / supply_usd) ELSE 0 END AS utilization_rate,
    data_source
FROM combined_with_filled
WHERE chain IS NOT NULL
