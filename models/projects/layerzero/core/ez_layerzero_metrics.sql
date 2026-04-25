{{
    config(
        materialized="incremental",
        snowflake_warehouse="LAYERZERO",
        database="layerzero",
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

with bridge_volume as (
    SELECT
        date,
        avg(bridge_volume) as bridge_volume
    FROM {{ ref('fact_layerzero_bridge_volume_all_chains') }}
    GROUP BY 1
)
, bridge_metrics as (
    SELECT
        date
        , sum(bridge_dau) as bridge_dau
        , sum(fees) as fees
        , sum(bridge_txns) as bridge_txns
    FROM {{ ref('ez_layerzero_metrics_by_chain') }}
    GROUP BY 1
)
, daily_supply_data as (
    SELECT
        date
        , emissions_native
        , premine_unlocks_native
        , burns_native
        , circulating_supply_native
    FROM {{ ref('fact_layerzero_daily_premine_unlocks') }}
)
, buyback_metrics as (
    SELECT
        date
        , buybacks_native
        , buybacks
    FROM {{ ref('fact_layerzero_zro_buybacks') }}
)
, date_spine as (
    SELECT * 
    FROM {{ ref('dim_date_spine') }}
    WHERE date BETWEEN '2020-03-16' AND TO_DATE(SYSDATE())
)
, market_metrics as (
    {{ get_coingecko_metrics("layerzero") }}
)

select
    date_spine.date
    , 'layerzero' as artemis_id

    --Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    --Usage Data
    , bridge_metrics.bridge_dau as bridge_dau
    , bridge_metrics.bridge_dau as dau
    , bridge_metrics.bridge_txns as bridge_txns
    , bridge_metrics.bridge_txns as txns
    , bridge_volume.bridge_volume as bridge_volume
    , bridge_volume.bridge_volume as volume

    --Fee Data
    , bridge_metrics.fees / price as fees_native
    , bridge_metrics.fees as bridge_fees
    , bridge_metrics.fees as fees

    --Revenue Data (Foundation buybacks of ZRO funded by ecosystem app revenue)
    , coalesce(buyback_metrics.buybacks, 0) as revenue
    , coalesce(buyback_metrics.buybacks, 0) as buybacks
    , coalesce(buyback_metrics.buybacks_native, 0) as buybacks_native

     --Supply Data
    , daily_supply_data.premine_unlocks_native as premine_unlocks_native
    , daily_supply_data.emissions_native as gross_emissions_native
    , daily_supply_data.burns_native as burns_native
    , daily_supply_data.circulating_supply_native as circulating_supply_native

    -- Turnover Metrics
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join market_metrics using (date)
left join bridge_metrics using (date)
left join bridge_volume using (date)
left join daily_supply_data using (date)
left join buyback_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
order by 1