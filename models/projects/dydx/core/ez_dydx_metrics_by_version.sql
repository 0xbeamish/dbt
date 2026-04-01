{{
    config(
        materialized="table",
        snowflake_warehouse="DYDX",
        database="dydx",
        schema="core",
        alias="ez_metrics_by_version",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_data_v4 as (
        select date, trading_volume
        from {{ ref("fact_dydx_v4_trading_volume") }}
    )
    , fees_data_v4 as (
        select date, fees
        from {{ ref("fact_dydx_v4_fees") }}
    )
    , chain_data_v4 as (
        select date, maker_fees, maker_rebates, txn_fees
        from {{ ref("fact_dydx_v4_txn_fees") }}
    )
    , trading_fees_v4 as (
        select date, total_fees
        from {{ ref("fact_dydx_v4_trading_fees") }}
    )
    , unique_traders_data_v4 as (
        select date, unique_traders
        from {{ ref("fact_dydx_v4_unique_traders") }}
    )
    , trading_volume_data as (
        select date, trading_volume
        from {{ ref("fact_dydx_trading_volume") }}
        where market_pair is null
    )
    , unique_traders_data as (
        select date, unique_traders
        from {{ ref("fact_dydx_unique_traders") }}
    )
    , token_incentives as (
        select
            day as date,
            sum(total_usd) as token_incentives
        from {{ref('fact_dydx_token_incentives')}}
        group by date
    )
    , combined_data as (
        select
            unique_traders_data.date as date
            , 'dydx' as artemis_id
            , 3 as version
            , unique_traders_data.unique_traders as perp_dau
            , unique_traders_data.unique_traders as dau
            , trading_volume_data.trading_volume as perp_volume
            , token_incentives.token_incentives as token_incentives
        from unique_traders_data
        left join trading_volume_data on unique_traders_data.date = trading_volume_data.date
        left join token_incentives on unique_traders_data.date = token_incentives.date
        union all
        select
            unique_traders_data_v4.date as date
            , 'dydx' as artemis_id
            , 4 as version
            , unique_traders as perp_dau
            , unique_traders as dau
            , trading_volume as perp_volume
            , NULL as token_incentives
        from unique_traders_data_v4
        left join trading_volume_data_v4 on unique_traders_data_v4.date = trading_volume_data_v4.date
        left join fees_data_v4 on unique_traders_data_v4.date = fees_data_v4.date
        left join chain_data_v4 on unique_traders_data_v4.date = chain_data_v4.date
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['combined_data'], column_name='version') }}
    )

select
    date_spine.date
    , 'dydx' as artemis_id
    , date_spine.version
    , combined_data.perp_dau
    , combined_data.dau
    , combined_data.perp_volume
    , combined_data.token_incentives
from date_spine
left join combined_data using (date, version)
