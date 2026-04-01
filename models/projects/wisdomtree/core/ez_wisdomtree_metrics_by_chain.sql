{{
    config(
        materialized = 'table',
        database = 'wisdomtree',
        schema = 'core',
        snowflake_warehouse = 'WISDOMTREE',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_chain'
    )
}}

WITH 
    fundamental_metrics AS (
        SELECT
            fm.date,
            LOWER(fm.chain) AS chain,
            SUM(fm.dau) AS dau,
            SUM(fm.txns) AS txns,
            SUM(fm.holder_count) AS token_holder_count,
            SUM(fm.transfer_volume_native * nd.nav) AS transfer_volume,
            SUM(fm.balance_native * nd.nav) AS tvl
        FROM {{ ref('fact_wisdomtree_fundamental_metrics') }} fm
        JOIN {{ ref('fact_wisdomtree_nav_aum_shares_metrics') }} nd
            ON fm.date = nd.date
            AND LOWER(fm.ticker) = LOWER(nd.ticker)
        GROUP BY 1, 2
    )
    , date_chain_spine AS (
        SELECT
            ds.date,
            fc.chain
        FROM {{ ref('dim_date_spine') }} ds
        CROSS JOIN (SELECT DISTINCT chain FROM fundamental_metrics) fc
        WHERE ds.date >= '2023-01-01'
        AND ds.date < TO_DATE(SYSDATE())
    )
SELECT
    dcs.date,
    dcs.chain,
    fm.dau,
    fm.txns,
    fm.token_holder_count,
    fm.transfer_volume,
    fm.tvl
FROM date_chain_spine dcs
LEFT JOIN fundamental_metrics fm
  ON dcs.date = fm.date
 AND dcs.chain = fm.chain
