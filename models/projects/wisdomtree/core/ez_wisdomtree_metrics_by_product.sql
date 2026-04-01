{{
    config(
        materialized = 'table',
        database = 'wisdomtree',
        schema = 'core',
        snowflake_warehouse = 'WISDOMTREE',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_product'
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
    )
    , fundamental_metrics AS (
        SELECT
            fm.date,
            LOWER(fm.ticker) AS ticker,
            SUM(fm.dau) AS dau,
            SUM(fm.txns) AS txns,
            SUM(fm.holder_count) AS token_holder_count,
            SUM(fm.mints_native) AS mints_native,
            SUM(fm.burns_native) AS burns_native,
            SUM(fm.mints_native - fm.burns_native) AS net_supply_change_native,
            SUM(fm.transfer_volume_native * nd.nav) AS transfer_volume,
            SUM(fm.balance_native * nd.nav) AS tvl,
            SUM(fm.balance_native) AS tvl_native
        FROM {{ ref('fact_wisdomtree_fundamental_metrics') }} fm
        JOIN nav_metrics nd
        ON fm.date = nd.date
        AND LOWER(fm.ticker) = nd.ticker
        GROUP BY 1, 2
    )
    , date_ticker_spine AS (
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
    dts.ticker AS product,

    fm.dau,
    fm.txns,
    fm.token_holder_count,
    fm.mints_native,
    fm.burns_native,
    fm.mints_native - fm.burns_native AS net_supply_change_native,
    fm.transfer_volume,
    fm.tvl,
    fm.tvl_native,

    nd.nav,
    nd.aum,
    nd.shares_outstanding AS num_of_shares,
    nd.tokenized_market_cap,
    nd.tokenized_market_cap_net_change

FROM date_ticker_spine dts
LEFT JOIN fundamental_metrics fm
  ON dts.date = fm.date AND dts.ticker = fm.ticker
LEFT JOIN nav_metrics nd
  ON dts.date = nd.date AND dts.ticker = nd.ticker