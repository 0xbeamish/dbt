{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
    )
}}

WITH unsupported_chains AS (
    SELECT 
        date,
        lower(chain) as chain,
        tvl
    FROM {{ ref("fact_uniswap_v4_unsupported_chains_tvl") }}
),
tvl AS (
    SELECT 
        date,
        lower(chain) as chain,
        SUM(tvl) AS tvl
    FROM {{ ref("fact_uniswap_v4_tvl_by_token_combined") }}
    GROUP BY 1,2
),
combined AS (
    SELECT
        COALESCE(t.date, u.date)  AS date,
        COALESCE(t.chain, u.chain) AS chain,
        COALESCE(t.tvl, u.tvl) AS tvl
    FROM tvl t
    FULL OUTER JOIN unsupported_chains u
        ON u.date = t.date
        AND u.chain = t.chain
),
date_spine AS (
    SELECT 
        date,
        c.chain
    FROM {{ ref("dim_date_spine") }}
    CROSS JOIN (SELECT DISTINCT chain FROM combined) c
    WHERE date < TO_DATE(SYSDATE())
        AND date >= (SELECT MIN(date) FROM combined)
)
SELECT 
    ds.date,
    ds.chain,
    c.tvl
FROM date_spine ds
LEFT JOIN combined c
    ON ds.date = c.date
    AND ds.chain = c.chain