{{
    config(
        materialized="incremental",
        database = 'ondo',
        schema = 'core',
        snowflake_warehouse = 'ONDO',
        alias = 'ez_metrics',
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

with date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date between '2023-01-26' and to_date(sysdate())
)
, fees as (
    select date, fee as fees from {{ ref("fact_ondo_ousg_fees") }}
)
, tvl as (
    select
        date,
        sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change,
        sum(tokenized_market_cap) as tokenized_market_cap,
    from {{ ref("ez_ondo_metrics_by_chain") }}
    group by 1
)
, ff_defillama_metrics as (
    select
        date,
        avg(tvl) as tvl
    from {{ ref("fact_defillama_protocol_tvls") }}
    where try_cast(defillama_protocol_id as int) = 2537
    group by 1
)
, supply as (
    select
        date,
        premine_unlocks_native,
        net_supply_change_native,
        circulating_supply_native
    from {{ ref("fact_ondo_daily_supply") }}
)
, market_data as (
    {{ get_coingecko_metrics("ondo-finance") }}
)
, ondo_gm_fundamentals as (
    select 
        date,
        spot_volume,
        spot_txns,
        spot_dau
    from {{ ref("fact_ondo_gm_fundamentals") }}
)
,  unique_holders as (
    select
        date,
        count(distinct token) as num_of_tokenized_companies, 
        count(distinct gm_token_holder) as tokenized_equities_holder_count
    from {{ ref("fact_ondo_gm_token_holders") }}
    group by 1
)
, dex_to_equity_volume_ratio as (
    with stock_trades as (
        select 
            date(block_timestamp) as date
            , sum(quantity) as quantity
        from {{ ref("fact_ondo_gm_stock_trades") }}
        group by 1
    )
    select
        ds.date
        , SUM(st.quantity) / NULLIF(SUM(md.underlying_volume), 0) AS dex_to_equity_volume_ratio
    from date_spine ds  
    left join stock_trades st on ds.date = st.date
    left join {{ ref("fact_ondo_gm_market_data") }} md on ds.date = DATE(md.timestamp)
    group by 1
)
, gm_token_supply_data AS (
    select
        date
        , sum(net_supply_change_native) as net_supply_change_native
        , sum(net_supply_change) as net_supply_change 
        , sum(net_shares_tokenized) as net_shares_tokenized
    from {{ ref("fact_ondo_mints_burns") }}
    group by 1
)
, arbitrage_opportunity as (
    select
        date
        , avg(arbitrage_opportunity) as arbitrage_opportunity
    from {{ ref("fact_ondo_arbitrage_opportunity") }}
    group by 1
)
, lending_supply as (
    select
        date
        , sum(balance) as lending_supply
    from {{ ref("fact_ondo_lending_supply") }}
    group by 1
)

select
    ds.date
    , 'ondo' as artemis_id

    -- Standardized Metrics
    -- Market Metrics
    ,market_data.price
    ,market_data.market_cap
    ,market_data.fdmc
    ,market_data.token_volume

    -- Usage Metrics
    ,tvl.tokenized_market_cap_net_change as tokenized_market_cap_net_change
    ,tvl.tokenized_market_cap as tokenized_market_cap -- NOTE: this already includes Ondo GM TVL
    ,ff_defillama_metrics.tvl as lending_tvl -- Flux Finance TVL
    ,ff_defillama_metrics.tvl as tvl
    ,ondo_gm_fundamentals.spot_volume as spot_volume -- Ondo GM tokenized stock volume
    ,ondo_gm_fundamentals.spot_volume as tokenized_shares_trading_volume -- Ondo GM tokenized stock volume
    ,ondo_gm_fundamentals.spot_txns as spot_txns -- Ondo GM tokenized stock trades
    ,ondo_gm_fundamentals.spot_dau as spot_dau -- Ondo GM tokenized stock traders

    , unique_holders.num_of_tokenized_companies
    , unique_holders.tokenized_equities_holder_count
    , dex_to_equity_volume_ratio.dex_to_equity_volume_ratio as dex_to_equity_volume_ratio
    , gm_token_supply_data.net_supply_change_native as net_shares_added
    , gm_token_supply_data.net_supply_change as net_tokenization
    , gm_token_supply_data.net_shares_tokenized as net_shares_tokenized
    , arbitrage_opportunity.arbitrage_opportunity as avg_tokenization_parity_gap
    , lending_supply.lending_supply as lending_supply

    -- Fee Metrics
    , fees.fees as fees

    -- Financial Statement Metrics
    , 0 as revenue
    , 0 as passive_revenue

    -- Supply Metrics
    , coalesce(supply.premine_unlocks_native, 0) as premine_unlocks_native
    , coalesce(supply.circulating_supply_native, 0) as circulating_supply_native
    , coalesce(supply.net_supply_change_native, 0) as net_supply_change_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join fees using (date)
left join tvl using (date)
left join ff_defillama_metrics using (date)
left join supply using (date)
left join market_data using (date)
left join ondo_gm_fundamentals using (date)
left join unique_holders using (date)
left join dex_to_equity_volume_ratio using (date)
left join gm_token_supply_data using (date)
left join arbitrage_opportunity using (date)
left join lending_supply using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())