{{
    config(
        materialized = 'incremental',
        database = 'wtgxx',
        schema = 'core',
        snowflake_warehouse = 'WTGXX',
        alias = 'ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    fundamental_metrics AS (
        SELECT
            date
            , SUM(dau) AS dau
            , SUM(txns) AS txns
            , SUM(holder_count) AS holder_count
            , SUM(mints_native) AS mints_native
            , SUM(burns_native) AS burns_native
            , SUM(transfer_volume_native) AS transfer_volume_native
        FROM {{ ref("fact_wisdomtree_fundamental_metrics") }}
        WHERE LOWER(ticker) = 'wtgxx'
        GROUP BY 1
    )
    , nav_data AS (
        SELECT
            date
            , nav
            , shares_outstanding
            , aum * 1e3 as aum
        FROM {{ ref("fact_wisdomtree_nav_aum_shares_metrics") }}
        WHERE LOWER(ticker) = 'wtgxx'
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM fundamental_metrics) AND date < to_date(sysdate())
    )
SELECT
    ds.date
    , 'wtgxx' AS artemis_id
    , nd.nav
    , fm.dau AS stablecoin_dau
    , fm.dau 
    , fm.txns AS stablecoin_txns
    , fm.txns 
    , fm.holder_count AS stablecoin_tokenholder_count
    , fm.mints_native
    , fm.burns_native
    , fm.mints_native - fm.burns_native AS net_supply_change_native
    , fm.transfer_volume_native * nd.nav AS stablecoin_transfer_volume
    , nd.shares_outstanding AS stablecoin_total_supply
    , nd.aum
    , SYSDATE() AS created_on
    , SYSDATE() AS modified_on
FROM date_spine ds
LEFT JOIN fundamental_metrics fm USING (date)
LEFT JOIN nav_data nd USING (date)
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
AND ds.date < to_date(sysdate())