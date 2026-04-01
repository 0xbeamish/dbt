{{
    config(
        materialized = 'incremental',
        database = 'wisdomtree',
        schema = 'core',
        snowflake_warehouse = 'WISDOMTREE',
        alias = 'ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    fundamental_metrics AS (
        SELECT
            fm.date
            , SUM(fm.dau) AS dau
            , SUM(fm.txns) AS txns
            , SUM(fm.holder_count) AS token_holder_count
            , SUM(fm.transfer_volume_native * nd.nav) AS transfer_volume 
        FROM {{ ref('fact_wisdomtree_fundamental_metrics') }} fm
        JOIN {{ ref('fact_wisdomtree_nav_aum_shares_metrics') }} nd
            ON fm.date = nd.date AND LOWER(fm.ticker) = LOWER(nd.ticker)
        GROUP BY 1
    )
    , nav_metrics AS (
        SELECT
            date,
            SUM(aum * 1e3) as aum,
            SUM(nav * shares_outstanding) AS tokenized_market_cap
        FROM {{ ref('fact_wisdomtree_nav_aum_shares_metrics') }}
        GROUP BY 1
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref('dim_date_spine') }}
        WHERE date >= '2023-01-01' AND date < to_date(sysdate())
    )

SELECT
    ds.date,
    'wisdomtree' as artemis_id,

    -- Fundamental Data
    fm.dau AS dau,
    fm.txns AS txns,
    nd.aum AS tvl,
    fm.token_holder_count AS token_holder_count,
    fm.transfer_volume AS transfer_volume,

    -- Usage Data
    nd.aum,
    nd.tokenized_market_cap,
    nd.tokenized_market_cap - LAG(nd.tokenized_market_cap) OVER (ORDER BY ds.date) as tokenized_market_cap_net_change,

    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM date_spine ds
LEFT JOIN fundamental_metrics fm USING (date)
LEFT JOIN nav_metrics nd USING (date)
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())