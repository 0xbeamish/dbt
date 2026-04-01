{{
    config(
        materialized="incremental",
        database="ostium",
        snowflake_warehouse="OSTIUM",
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
    ostium_data as (
        select
            date
            , trades
            , traders
            , markets
            , volume_usd
            , total_fees
        from {{ ref("fact_ostium_metrics") }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
                'ostium_data'
            ]
        ) }}
    )
select
    date_spine.date
    --Standardized Metrics
    --Usage Metrics
    , coalesce(ostium_data.trades, 0) as perp_txns
    , coalesce(ostium_data.traders, 0) as perp_dau
    , coalesce(ostium_data.markets, 0) as perp_markets
    , coalesce(ostium_data.volume_usd, 0) as perp_volume
    --Cashflow Metrics
    , coalesce(greatest(ostium_data.total_fees, 0), 0) as perp_fees
    , coalesce(greatest(ostium_data.total_fees, 0), 0) as fees
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join ostium_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())