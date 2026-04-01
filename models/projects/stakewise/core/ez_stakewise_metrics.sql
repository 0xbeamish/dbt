{{
    config(
        materialized="incremental",
        snowflake_warehouse="STAKEWISE",
        database="stakewise",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    staked_eth_metrics as (
        select
            date,
            'ethereum' as chain,
            num_staked_eth,
            amount_staked_usd,
            num_staked_eth_net_change,
            amount_staked_usd_net_change
        from {{ ref('fact_stakewise_staked_eth_count_with_USD_and_change') }}
    )
    , market_data as ({{ get_coingecko_metrics('stakewise') }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'staked_eth_metrics',
                'market_data'
            ]
        ) }}
    )
select
    date_spine.date
    , 'stakewise' as artemis_id
    
     --Market Data
    , market_data.price
    , market_data.market_cap as market_cap
    , market_data.fdmc
    , market_data.token_volume

    --Usage Data
    , staked_eth_metrics.num_staked_eth as lst_tvl_native
    , staked_eth_metrics.amount_staked_usd as lst_tvl
    , staked_eth_metrics.num_staked_eth as tvl_native
    , staked_eth_metrics.amount_staked_usd as tvl

    --Token Turnover/Other Data
    , market_data.token_turnover_fdv
    , market_data.token_turnover_circulating
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join staked_eth_metrics using (date)
left join market_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
