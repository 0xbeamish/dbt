{{
    config(
        materialized='view',
        tags=['coinglass', 'etf']
    )
}}

-- Generic ETF metrics by ticker with forward-fill and AUM calculation
-- Replaces per-asset ez model logic (date spine, forward fill, price join)
-- Downstream ez models filter by asset

-- Daily prices for all ETF assets via seed map
with prices as (
    select
        am.asset
        , p.date
        , p.shifted_token_price_usd as price_usd
    from {{ ref('seed_coinglass_to_coingecko_asset_map') }} am
    inner join {{ ref('fact_coingecko_token_date_adjusted_gold') }} p
        on am.coingecko_id = p.coingecko_id
)

-- Flow-based data (all assets)
, flow_data as (
    select
        date
        , asset
        , ticker
        , flow_native
        , flow_usd
        , cumulative_flow_usd
        , cumulative_holdings_native
        , price_usd as flow_price_usd
    from {{ ref('fact_coinglass_etf_flow_history') }}
)

-- History by issuer data (bitcoin + ethereum only, preferred source for holdings)
, history_data as (
    select
        date
        , asset
        , ticker
        , holdings_change_24h
        , net_assets_change_24h_usd
        , holdings_native
        , net_assets_usd
        , premium_discount_percent
    from {{ ref('fact_coinglass_etf_history_by_issuer') }}
)

-- Volume data from historical OHLCV price endpoint (bitcoin only)
, volume_data as (
    select date, asset, ticker, volume_usd as etf_spot_volume
    from {{ ref('fact_coinglass_etf_price_history') }}
)

-- Blend: flow data for flows, history_by_issuer for holdings/AUM
-- IMPORTANT: etf_flows must always come from flow_history (actual investor flows).
-- net_assets_change_24h_usd includes price appreciation, not just flows.
, combined as (
    select
        coalesce(h.date, f.date) as date
        , coalesce(h.asset, f.asset) as asset
        , coalesce(h.ticker, f.ticker) as ticker
        -- Flows: always use flow_history (pure investor flows)
        , f.flow_native as etf_flows_native
        , f.flow_usd as etf_flows
        , f.cumulative_flow_usd as etf_cumulative_flow
        -- Holdings: prefer history_by_issuer (direct issuer-reported holdings)
        , coalesce(h.holdings_native, f.cumulative_holdings_native) as etf_aum_native
        -- Raw AUM: use net_assets from history if available, else holdings * price
        , coalesce(h.net_assets_usd, f.cumulative_holdings_native * f.flow_price_usd) as raw_etf_aum
        -- Premium/discount to NAV (API returns %, convert to decimal: 1% = 0.01)
        , h.premium_discount_percent / 100 as etf_premium_discount_to_nav
        -- Volume: daily trading volume in USD
        , v.etf_spot_volume
    from flow_data f
    left join history_data h
        on f.date = h.date
        and f.asset = h.asset
        and f.ticker = h.ticker
    left join volume_data v
        on f.date = v.date
        and f.asset = v.asset
        and f.ticker = v.ticker
)

-- Date spine: every date × every (asset, ticker) combo for complete coverage
, date_spine as (
    select
        d.date
        , dims.asset
        , dims.ticker
    from {{ ref('dim_date_spine') }} d
    cross join (select distinct asset, ticker from combined) dims
    where d.date >= (select min(date) from combined where combined.asset = dims.asset)
        and d.date < to_date(sysdate())
)

-- Forward-fill holdings on non-trading days
, with_forward_fill as (
    select
        ds.date
        , ds.asset
        , ds.ticker
        , combined.etf_flows_native
        , combined.etf_flows
        , combined.etf_cumulative_flow
        -- Forward-fill native holdings from last trading day
        , coalesce(
            combined.etf_aum_native,
            last_value(combined.etf_aum_native ignore nulls) over (
                partition by ds.asset, ds.ticker
                order by ds.date
                rows between unbounded preceding and current row
            )
        ) as etf_aum_native
        , prices.price_usd
        , combined.raw_etf_aum
        -- Forward-fill premium/discount from last trading day
        , coalesce(
            combined.etf_premium_discount_to_nav,
            last_value(combined.etf_premium_discount_to_nav ignore nulls) over (
                partition by ds.asset, ds.ticker
                order by ds.date
                rows between unbounded preceding and current row
            )
        ) as etf_premium_discount_to_nav
        , combined.etf_spot_volume
    from date_spine ds
    left join combined
        on ds.date = combined.date
        and ds.asset = combined.asset
        and ds.ticker = combined.ticker
    left join prices
        on ds.date = prices.date
        and ds.asset = prices.asset
)

select
    date
    , asset
    , ticker
    , etf_flows_native
    , etf_flows
    , etf_cumulative_flow
    , etf_aum_native
    -- On trading days use reported AUM, on non-trading days use forward-filled holdings * daily price
    , coalesce(raw_etf_aum, etf_aum_native * price_usd) as etf_aum
    , etf_premium_discount_to_nav
    , etf_spot_volume
from with_forward_fill
