{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        database="polymarket",
        schema="core",
        alias="ez_metrics",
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

SELECT 
    polymarket_prediction_markets.date
    , 'polymarket' as artemis_id

    -- Standardized Metrics

    -- Bespoke Metrics
    , trump_prediction_market_100k_buy_order_price
    , kamala_prediction_market_100k_buy_order_price
    , trump_prediction_market_100k_sell_order_price
    , kamala_prediction_market_100k_sell_order_price

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

-- TODO: hardcoding for now after we remove the fact table from the dbt project. Soon we will add additional data
FROM PC_DBT_DB.PROD.FACT_POLYMARKET_PREDICTION_MARKETS polymarket_prediction_markets
where true
{{ ez_metrics_incremental('polymarket_prediction_markets.date', backfill_date) }}
