{{
    config(
        materialized="table",
        snowflake_warehouse="SCALLOP",
        database="scallop",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH 
    defillama_tvl AS (
        SELECT
            date, 
            SUM(tvl) AS tvl
        FROM {{ ref("fact_defillama_protocol_tvls") }}
        WHERE try_cast(defillama_protocol_id AS int) = 1961 OR try_cast(defillama_protocol_id AS int) = 5087
            -- This includes Scallop Lending and Scallop DEX Aggregator
        GROUP BY 1
    )

    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM defillama_tvl)
          AND date < to_date(sysdate())
    )

    , defillama_tvl_forwardfill AS (
        SELECT
            d.date,
            LAST_VALUE(t.tvl IGNORE NULLS) OVER (
                ORDER BY d.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS tvl
        FROM date_spine d
        LEFT JOIN defillama_tvl t ON d.date = t.date
    )

    , market_data AS (
        {{ get_coingecko_metrics("scallop-2") }}
    )

SELECT
    d.date, 
    'sui' AS chain,
    'scallop' AS artemis_id,

    -- Standardized Metrics

    -- Market Metrics
    m.price AS price,
    m.market_cap AS market_cap,
    m.fdmc AS fdmc,
    m.token_volume AS token_volume,

    -- Usage Metrics
    d.tvl AS tvl,

    -- Other Metrics
    m.token_turnover_circulating AS token_turnover_circulating,
    m.token_turnover_fdv AS token_turnover_fdv
FROM defillama_tvl_forwardfill d
LEFT JOIN market_data m USING (date)