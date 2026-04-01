{{
    config(
        materialized="incremental",
        snowflake_warehouse="ACROSS",
        database="across",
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
    bridge_volume as (
        select date, bridge_volume
        from {{ ref("fact_across_bridge_volume") }}
        where chain is null
    ),
    bridge_flows as (
        select date, SUM(inflow) as inflow, SUM(outflow) as outflow
        from {{ ref("fact_across_bridge_volume") }}
        where chain is not null
        group by 1
    ),
    bridge_daa as (
        select date, bridge_daa
        from {{ ref("fact_across_bridge_daa") }}
    ),
    price_data as ({{ get_coingecko_metrics("across") }}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'bridge_volume',
                'bridge_flows',
                'bridge_daa',
                'price_data'
            ]
        ) }}
    )
select
    date_spine.date as date
    , 'across' as artemis_id

    --Market Data
    , price_data.price as price
    , price_data.market_cap as market_cap
    , price_data.fdmc as fdmc
    , price_data.token_volume as token_volume

    --Bridge Data
    , bridge_daa.bridge_daa
    , bridge_volume.bridge_volume
    , bridge_daa.bridge_daa as bridge_dau
    , bridge_flows.inflow
    , bridge_flows.outflow

    --Token Turnover/Other Data
    , price_data.token_turnover_circulating as token_turnover_circulating
    , price_data.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join bridge_volume using (date)
left join bridge_daa using (date)
left join bridge_flows using (date)
left join price_data using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
