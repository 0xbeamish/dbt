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
    {% if is_incremental() %}
    WHERE date >= (SELECT dateadd(day, -3   , MAX(date)) FROM {{ this }})
    {% endif %}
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
    {% if is_incremental() %}
    WHERE date >= (SELECT dateadd(day, -3   , MAX(date)) FROM {{ this }})
    {% endif %}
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
    -- Calculate TVL (supply for lending protocols)
    supply_usd AS tvl_usd,
    -- Calculate utilization rate
    CASE
        WHEN supply_usd > 0 THEN (borrows_usd / supply_usd)
        ELSE 0
    END AS utilization_rate,
    data_source
FROM aggregated
