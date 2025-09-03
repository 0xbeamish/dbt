{{
    config(
        materialized="incremental",
        snowflake_warehouse="COLLECTOR_CRYPT",
        database="collector_crypt",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with collector_crypt_metrics as (
        select
            day as date
            , txns
            , dau
            , volume
            , fees
            , revenue
            , expenses
            , earnings
        from {{ ref("fact_collector_crypt_metrics") }}
    )
    , price_data as ({{ get_coingecko_metrics("collector-crypt") }})

    , date_spine as (
        select
            date
        from {{ ref("dim_date_spine") }}
        WHERE date >= '2024-11-21' AND date < to_date(sysdate())
    )

select
    d.date
    , 'collector_crypt' as artemis_id

    -- Standardized metrics
    -- Market Metrics
    , price_data.price as price
    , price_data.market_cap as market_cap
    , price_data.fdmc as fdmc
    , price_data.token_volume as token_volume

    -- Usage Metrics
    , collector_crypt_metrics.txns
    , collector_crypt_metrics.dau
    , collector_crypt_metrics.volume as spot_volume

    -- Financial Metrics
    , collector_crypt_metrics.fees
    , collector_crypt_metrics.revenue
    , collector_crypt_metrics.expenses
    , collector_crypt_metrics.earnings

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine d
left join price_data
    on d.date = price_data.date
left join collector_crypt_metrics
    on d.date = collector_crypt_metrics.date
where true
{{ ez_metrics_incremental('d.date', backfill_date) }}
and collector_crypt_metrics.date < to_date(sysdate())