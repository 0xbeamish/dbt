{{
    config(
        materialized="incremental",
        snowflake_warehouse="GATE_IO",
        database="gate_io",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        group="ez_metrics",
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
cex_metrics as (
    {{ get_cex_metrics("gateio") }}
)
, spot_txns as (
    {{ get_cex_spot_trades("gateio") }}
)
, perp_metrics as (
    {{ get_cex_futures_metrics("cryptodotcom") }}
)
, oi_metrics as (
    {{ get_cex_futures_oi_metrics("cryptodotcom") }}
)
, xstocks_aum as (
    select
        date
        , sum(aum) as xstocks_tokenized_aum
    from {{ ref("fact_xstocks_cex_aum") }}
    where label = 'Gateio'
    group by 1
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'cex_metrics',
            'spot_txns',
            'perp_metrics',
            'oi_metrics',
            'xstocks_aum'
        ]
    ) }}
)

select
    date_spine.date
    , spot_volume
    , spot_txns.trade_count as spot_txns
    , perp_metrics.perp_volume
    , oi_metrics.open_interest
    , xstocks_aum.xstocks_tokenized_aum
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join cex_metrics using (date)
left join spot_txns using (date)
left join perp_metrics using (date)
left join oi_metrics using (date)
left join xstocks_aum using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())