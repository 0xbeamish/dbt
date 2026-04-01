{{
    config(
        materialized="incremental",
        snowflake_warehouse="IMMUTABLE_X",
        database="immutable_x",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    nft_metrics as ({{ get_nft_metrics("immutable_x") }}),
    price_data as ({{ get_coingecko_metrics("immutable-x") }}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'nft_metrics',
                'price_data'
            ]
        ) }}
    )
select
    date_spine.date
    , 'immutable_x' as artemis_id

    -- Market Data Metrics
    , price
    , market_cap as market_cap
    , fdmc

    --Usage Data
    , nft_trading_volume AS chain_nft_trading_volume

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join nft_metrics using (date)
left join price_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
