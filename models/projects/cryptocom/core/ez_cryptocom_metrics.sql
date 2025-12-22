{{
    config(
        materialized="incremental",
        snowflake_warehouse="CRYPTOCOM",
        database="cryptocom",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
cex_metrics as (
    {{ get_cex_metrics("cryptodotcom") }}
)
, spot_txns as (
    {{ get_cex_spot_trades("cryptodotcom") }}
)
, perp_metrics as (
    {{ get_cex_futures_metrics("cryptodotcom") }}
)
, oi_metrics as (
    {{ get_cex_futures_oi_metrics("cryptodotcom") }}
)

select
    date
    , spot_volume
    , spot_txns.trade_count as spot_txns
    , perp_metrics.perp_volume
    , oi_metrics.open_interest
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from cex_metrics
left join spot_txns using(date)
left join perp_metrics using(date)
left join oi_metrics using(date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())