{{
    config(
        materialized='incremental',
        snowflake_warehouse='OPTIMISM_TVL_WH',
        database='derive',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var('backfill_columns', []),
        merge_exclude_columns=['created_on'] if not var('backfill_columns', []) else none,
        full_refresh=var("full_refresh", false),
        tags=['ez_metrics', 'ai_agent_enabled']
    )
}}

/*
Derive Protocol Metrics
- Derive (formerly Lyra Finance) is a decentralized options and perpetuals protocol
- Built on Derive L2 (OP Stack rollup on Optimism)
- Data source: Native on-chain TVL via forward_filled_address_balances macro
- CoinGecko token: derive (DRV)
*/

with derive_tvl as (
    select
        date,
        sum(balance) as tvl
    from {{ ref('fact_derive_optimism_tvl') }}
    group by date
)
, derive_market_data as (
    {{ get_coingecko_metrics('derive') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'derive_tvl',
            'derive_market_data'
        ]
    )}}
)

select
    date_spine.date
    , 'derive' as app
    , 'DeFi' as category

    -- Market Metrics
    , derive_market_data.price
    , derive_market_data.market_cap
    , derive_market_data.fdmc
    , derive_market_data.token_volume

    -- Usage Metrics (Native On-Chain TVL)
    , derive_tvl.tvl

    -- Other Metrics
    , derive_market_data.token_turnover_circulating
    , derive_market_data.token_turnover_fdv
from date_spine
left join derive_tvl using (date)
left join derive_market_data using (date)
where derive_tvl.tvl is not null
