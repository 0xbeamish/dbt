{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYDRATION",
        database="hydration",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date
            , txns
            , daa
            , fees_native
            , fees_usd as fees
        from {{ ref("fact_hydration_fundamental_metrics") }}
    ),
    market_metrics as ({{ get_coingecko_metrics('hydradx') }}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'market_metrics'
            ]
        ) }}
    )
select
    date_spine.date
    , 'hydration' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , fundamental_data.daa as chain_dau
    , fundamental_data.daa as dau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns

    -- Fee Data
    , fundamental_data.fees_native as fees_native
    , fundamental_data.fees as fees

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
