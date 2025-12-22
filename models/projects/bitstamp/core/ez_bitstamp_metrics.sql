{{
    config(
        materialized="incremental",
        snowflake_warehouse="BITSTAMP",
        database="bitstamp",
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
    {{ get_cex_metrics("bitstamp") }}
)
, spot_txns as (
    {{ get_cex_spot_trades("bitstamp") }}
)

select
    date
    , spot_volume
    , spot_txns.trade_count as spot_txns
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from cex_metrics
left join spot_txns using(date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())