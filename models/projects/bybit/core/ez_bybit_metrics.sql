{{
    config(
        materialized="incremental",
        snowflake_warehouse="BYBIT",
        database="bybit",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics", "ai_agent_enabled"],
        group="ez_metrics",
    )
}}

{% set backfill_date = var("backfill_date", None) %}


with
cex_metrics as (
    {{ get_cex_metrics("bybit") }}
)

, perp_metrics as (
    {{ get_cex_futures_metrics("bybit") }}
)

, oi_metrics as (
    {{ get_cex_futures_oi_metrics("bybit") }}
)
, spot_txns as (
    {{ get_cex_spot_trades("bybit") }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'cex_metrics',
            'perp_metrics',
            'oi_metrics',
            'spot_txns'
        ]
    ) }}
)

select
    date_spine.date
    , spot_volume
    , perp_volume
    , open_interest
    , spot_txns.trade_count as spot_txns
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join cex_metrics using (date)
left join perp_metrics using (date)
left join oi_metrics using (date)
left join spot_txns using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())