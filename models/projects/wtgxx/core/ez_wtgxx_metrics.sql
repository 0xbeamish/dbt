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
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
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
    , stablecoin_data AS (
        {{ get_stablecoin_metrics("WTGXX", breakdown='symbol', backfill_date=backfill_date) }}
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2023-11-06' AND date < to_date(sysdate())
    )
SELECT
    ds.date
    , 'wtgxx' AS artemis_id

    -- Stablecoin Metrics
    , sd.stablecoin_transfer_volume 
    , sd.stablecoin_txns
    , sd.stablecoin_dau
    , sd.stablecoin_mau
    , sd.artemis_stablecoin_transfer_volume
    , sd.artemis_stablecoin_txns
    , sd.artemis_stablecoin_dau
    , sd.artemis_stablecoin_mau
    , sd.p2p_stablecoin_transfer_volume
    , sd.p2p_stablecoin_txns
    , sd.p2p_stablecoin_dau
    , sd.p2p_stablecoin_mau
    , sd.tokenholder_count
    , sd.p2p_tokenholder_count
    , sd.stablecoin_total_supply
    , sd.p2p_stablecoin_total_supply

    -- Bespoke Metrics
    , nd.nav
    , fm.mints_native
    , fm.burns_native
    , nd.aum
    , fm.mints_native - fm.burns_native AS net_supply_change_native
    , SYSDATE() AS created_on
    , SYSDATE() AS modified_on
FROM date_spine ds
LEFT JOIN fundamental_metrics fm USING (date)
LEFT JOIN nav_data nd USING (date)
LEFT JOIN stablecoin_data sd USING (date)
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
AND ds.date < to_date(sysdate())