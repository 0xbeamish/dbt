{{
    config(
        materialized="table",
        snowflake_warehouse="WALRUS",
        database="walrus",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2025-03-25'
        AND date < to_date(sysdate())
    )

    -- Have to filter out parquet rows where tvl_net_change is not null because it caused duplicates
    , clean_parquet AS (
        SELECT
            parquet_raw:date::date AS date
            , MODE(parquet_raw:active_blobs::int) AS active_blobs
            , MODE(parquet_raw:dau::int) AS dau
            , MODE(parquet_raw:txns::int) AS txns
            , MODE(parquet_raw:fees::float) AS fees
            , MODE(parquet_raw:tvl::float) AS tvl
        FROM {{source('PROD_LANDING', 'raw_sui_ez_walrus_metrics_parquet')}}
        WHERE parquet_raw:tvl_net_change::float IS NULL
        GROUP BY 1
    )

SELECT DISTINCT
    date_spine.date
    , 'walrus' AS artemis_id
    , 'sui' AS chain

    -- Standardized Metrics

    -- Usage Data
    , clean_parquet.dau AS da_dau
    , clean_parquet.dau
    , clean_parquet.txns AS da_txns
    , clean_parquet.txns
    , clean_parquet.tvl AS total_staked_native

    -- Fee Data
    , clean_parquet.fees AS fees

    -- Bespoke Metrics
    , clean_parquet.active_blobs
FROM date_spine
LEFT JOIN clean_parquet USING (date)