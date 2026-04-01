{{
    config(
        materialized = 'table',
        database = 'wisdomtree',
        schema = 'core',
        snowflake_warehouse = 'WISDOMTREE',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_bucket'
    )
}}

WITH 
nav_metrics AS (
    SELECT
        date,
        LOWER(ticker) AS ticker,
        aum * 1e3 AS aum,
        nav,
        shares_outstanding,
        nav * shares_outstanding AS tokenized_market_cap,
        (nav * shares_outstanding)
            - LAG(nav * shares_outstanding) OVER (PARTITION BY LOWER(ticker) ORDER BY date)
            AS tokenized_market_cap_net_change
    FROM {{ ref('fact_wisdomtree_nav_aum_shares_metrics') }}
),
fundamental_metrics AS (
    SELECT
        fm.date,
        LOWER(fm.ticker) AS ticker,
        SUM(fm.dau) AS dau,
        SUM(fm.txns) AS txns,
        SUM(fm.holder_count) AS token_holder_count,
        SUM(fm.transfer_volume_native * nd.nav) AS transfer_volume,
        SUM(fm.balance_native * nd.nav) AS tvl,
        SUM(fm.balance_native) AS tvl_native
    FROM {{ ref('fact_wisdomtree_fundamental_metrics') }} fm
    JOIN nav_metrics nd
      ON fm.date = nd.date
     AND LOWER(fm.ticker) = nd.ticker
    GROUP BY 1, 2
),
date_ticker_spine AS (
    SELECT
        ds.date,
        nt.ticker
    FROM {{ ref('dim_date_spine') }} ds
    CROSS JOIN (SELECT DISTINCT LOWER(ticker) AS ticker FROM nav_metrics) nt
    WHERE ds.date >= '2023-01-01'
      AND ds.date < TO_DATE(SYSDATE())
)

SELECT
    dts.date,
    CASE 
        WHEN dts.ticker IN ('wtgxx') THEN 'Money Market Fund'
        WHEN dts.ticker IN ('spxux', 'techx') THEN 'Equity Index Fund'
        WHEN dts.ticker IN ('wtlgx', 'wtstx', 'wttsx', 'tipsx', 'flttx', 'wtsix', 'wtsyx') THEN 'Fixed Income Fund'
        WHEN dts.ticker IN ('eqtyx', 'lngvx', 'modrx') THEN 'Asset Allocation Fund'
    END AS bucket,

    SUM(nd.aum) AS aum,
    SUM(nd.shares_outstanding) AS num_of_shares,
    SUM(nd.tokenized_market_cap) AS tokenized_market_cap,
    SUM(nd.tokenized_market_cap_net_change) AS tokenized_market_cap_net_change,

    SUM(fm.dau) AS dau,
    SUM(fm.txns) AS txns,
    SUM(fm.token_holder_count) AS token_holder_count,
    SUM(fm.transfer_volume) AS transfer_volume,
    SUM(fm.tvl) AS tvl,
    SUM(fm.tvl_native) AS tvl_native

FROM date_ticker_spine dts
LEFT JOIN nav_metrics nd
  ON dts.date = nd.date AND dts.ticker = nd.ticker
LEFT JOIN fundamental_metrics fm
  ON dts.date = fm.date AND dts.ticker = fm.ticker
GROUP BY 1, 2