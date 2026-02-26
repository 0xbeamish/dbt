{{
    config(
        materialized="incremental",
        snowflake_warehouse="chain_dat",
        database="chain_dat",
        schema="core",
        alias="ez_metrics_by_token",
        incremental_strategy="merge",
        unique_key=["date", "token"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["dat_ez_metrics", "ai_agent_enabled"],
    )
}}

{% set backfill_date = var("backfill_date", none) %}

-- Note: This date_spine now includes weekends (previously filtered out with dayofweek not in (0,6))
-- Weekends are needed for chart continuity and are forward-filled in all_dats_with_weekends CTE
with date_spine as (
    select date
    from {{ ref('dim_date_spine') }}
    where date >= '2024-01-01'
    and date < to_date(sysdate())  -- Exclude today to avoid incomplete data
)

-- Price CTEs
, eth_price as (
    {{ get_coingecko_price_with_current_day('ethereum') }}
)

, btc_price as (
    {{ get_coingecko_price_with_current_day('bitcoin') }}
)

, sol_price as (
    {{ get_coingecko_price_with_current_day('solana') }}
)

, bnb_price as (
    {{ get_coingecko_price_with_current_day('binancecoin') }}
)

, hype_price as (
    {{ get_coingecko_price_with_current_day('hyperliquid') }}
)

-- Supply CTEs
, eth_supply as (
    select
        date
        , circulating_supply_native
    from {{ ref('ez_ethereum_metrics') }}
)

, btc_supply as (
    select
        date
        , circulating_supply_native
    from {{ ref('ez_bitcoin_metrics') }}
)

, sol_supply as (
    select
        date
        , circulating_supply as circulating_supply_native
    from {{ ref('fact_solana_supply_data') }}
)

, bnb_supply as (
    select
        date
        , circulating_supply_native
    from {{ ref('ez_bsc_metrics') }}
)

, hype_supply as (
    select
        date
        , circulating_supply_native
    from {{ ref('fact_hyperliquid_supply_data') }}
)

-- ETH DAT CTEs
, bmnr as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_bmnr_metrics') }}
)

, sbet as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_sbet_metrics') }}
)

, ethz as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_ethz_metrics') }}
)

, ethm as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_ethm_metrics') }}
)

, btbt as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_btbt_metrics') }}
)

, btcs as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_btcs_metrics') }}
)

, fgnx as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_fgnexus_metrics') }}
)

-- BTC DAT CTEs
, microstrategy as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_microstrategy_metrics') }}
)

, metaplanet as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_metaplanet_metrics') }}
)

, xxi as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_xxi_metrics') }}
)

, bstr as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_bstr_metrics') }}
)

, naka as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_naka_metrics') }}
)

, abtc as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_abtc_metrics') }}
)

-- SOL DAT CTEs
, dfdv as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_dfdv_metrics') }}
)

, upxi as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_upxi_metrics') }}
)

, helius_dat as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_helius_dat_metrics') }}
)

, forward_industries as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_forward_industries_metrics') }}
)

, sharps_technology as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_sharps_technology_metrics') }}
)

-- BNB DAT CTEs
, bnc as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_bnc_metrics') }}
)

-- HYPE DAT CTEs
, hyperion_defi as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_hyperion_defi_metrics') }}
)

, hyperliquid_strategies as (
    select date, mc, nav, num_of_tokens, share_volume, fully_diluted_market_cap, historical_volatility
    from {{ ref('ez_hyperliquid_strategies_metrics') }}
)

-- ETH DAT Aggregation
, eth_dat as (
    select
        date_spine.date
        , 'ETH' as token
        , coalesce(bmnr.mc, 0) + coalesce(sbet.mc, 0) + coalesce(ethz.mc, 0) + coalesce(ethm.mc, 0) + coalesce(btbt.mc, 0) + coalesce(btcs.mc, 0) + coalesce(fgnx.mc, 0) as mc
        , coalesce(bmnr.fully_diluted_market_cap, 0) + coalesce(sbet.fully_diluted_market_cap, 0) + coalesce(ethz.fully_diluted_market_cap, 0) + coalesce(ethm.fully_diluted_market_cap, 0) + coalesce(btbt.fully_diluted_market_cap, 0) + coalesce(btcs.fully_diluted_market_cap, 0) + coalesce(fgnx.fully_diluted_market_cap, 0) as fully_diluted_market_cap
        , coalesce(bmnr.nav, 0) + coalesce(sbet.nav, 0) + coalesce(ethz.nav, 0) + coalesce(ethm.nav, 0) + coalesce(btbt.nav, 0) + coalesce(btcs.nav, 0) + coalesce(fgnx.nav, 0) as nav
        , coalesce(bmnr.num_of_tokens, 0) + coalesce(sbet.num_of_tokens, 0) + coalesce(ethz.num_of_tokens, 0) + coalesce(ethm.num_of_tokens, 0) + coalesce(btbt.num_of_tokens, 0) + coalesce(btcs.num_of_tokens, 0) + coalesce(fgnx.num_of_tokens, 0) as num_of_tokens
        , coalesce(bmnr.share_volume, 0) + coalesce(sbet.share_volume, 0) + coalesce(ethz.share_volume, 0) + coalesce(ethm.share_volume, 0) + coalesce(btbt.share_volume, 0) + coalesce(btcs.share_volume, 0) + coalesce(fgnx.share_volume, 0) as share_volume
        , coalesce((coalesce(bmnr.mc, 0) * coalesce(bmnr.historical_volatility, 0) + coalesce(sbet.mc, 0) * coalesce(sbet.historical_volatility, 0) + coalesce(ethz.mc, 0) * coalesce(ethz.historical_volatility, 0) + coalesce(ethm.mc, 0) * coalesce(ethm.historical_volatility, 0) + coalesce(btbt.mc, 0) * coalesce(btbt.historical_volatility, 0) + coalesce(btcs.mc, 0) * coalesce(btcs.historical_volatility, 0) + coalesce(fgnx.mc, 0) * coalesce(fgnx.historical_volatility, 0)) / nullif(coalesce(bmnr.mc, 0) + coalesce(sbet.mc, 0) + coalesce(ethz.mc, 0) + coalesce(ethm.mc, 0) + coalesce(btbt.mc, 0) + coalesce(btcs.mc, 0) + coalesce(fgnx.mc, 0), 0), 0) as historical_volatility
        , eth_price.price as token_price
        , eth_supply.circulating_supply_native
    from date_spine
    left join bmnr on date_spine.date = bmnr.date
    left join sbet on date_spine.date = sbet.date
    left join ethz on date_spine.date = ethz.date
    left join ethm on date_spine.date = ethm.date
    left join btbt on date_spine.date = btbt.date
    left join btcs on date_spine.date = btcs.date
    left join fgnx on date_spine.date = fgnx.date
    left join eth_price on date_spine.date = eth_price.date
    left join eth_supply on date_spine.date = eth_supply.date
)

-- BTC DAT Aggregation
, btc_dat as (
    select
        date_spine.date
        , 'BTC' as token
        , coalesce(microstrategy.mc, 0) + coalesce(metaplanet.mc, 0) + coalesce(xxi.mc, 0) + coalesce(bstr.mc, 0) + coalesce(naka.mc, 0) + coalesce(abtc.mc, 0) as mc
        , coalesce(microstrategy.fully_diluted_market_cap, 0) + coalesce(metaplanet.fully_diluted_market_cap, 0) + coalesce(xxi.fully_diluted_market_cap, 0) + coalesce(bstr.fully_diluted_market_cap, 0) + coalesce(naka.fully_diluted_market_cap, 0) + coalesce(abtc.fully_diluted_market_cap, 0) as fully_diluted_market_cap
        , coalesce(microstrategy.nav, 0) + coalesce(metaplanet.nav, 0) + coalesce(xxi.nav, 0) + coalesce(bstr.nav, 0) + coalesce(naka.nav, 0) + coalesce(abtc.nav, 0) as nav
        , coalesce(microstrategy.num_of_tokens, 0) + coalesce(metaplanet.num_of_tokens, 0) + coalesce(xxi.num_of_tokens, 0) + coalesce(bstr.num_of_tokens, 0) + coalesce(naka.num_of_tokens, 0) + coalesce(abtc.num_of_tokens, 0) as num_of_tokens
        , coalesce(microstrategy.share_volume, 0) + coalesce(metaplanet.share_volume, 0) + coalesce(xxi.share_volume, 0) + coalesce(bstr.share_volume, 0) + coalesce(naka.share_volume, 0) + coalesce(abtc.share_volume, 0) as share_volume
        , coalesce((coalesce(microstrategy.mc, 0) * coalesce(microstrategy.historical_volatility, 0) + coalesce(metaplanet.mc, 0) * coalesce(metaplanet.historical_volatility, 0) + coalesce(xxi.mc, 0) * coalesce(xxi.historical_volatility, 0) + coalesce(bstr.mc, 0) * coalesce(bstr.historical_volatility, 0) + coalesce(naka.mc, 0) * coalesce(naka.historical_volatility, 0) + coalesce(abtc.mc, 0) * coalesce(abtc.historical_volatility, 0)) / nullif(coalesce(microstrategy.mc, 0) + coalesce(metaplanet.mc, 0) + coalesce(xxi.mc, 0) + coalesce(bstr.mc, 0) + coalesce(naka.mc, 0) + coalesce(abtc.mc, 0), 0), 0) as historical_volatility
        , btc_price.price as token_price
        , btc_supply.circulating_supply_native
    from date_spine
    left join microstrategy on date_spine.date = microstrategy.date
    left join metaplanet on date_spine.date = metaplanet.date
    left join xxi on date_spine.date = xxi.date
    left join bstr on date_spine.date = bstr.date
    left join naka on date_spine.date = naka.date
    left join abtc on date_spine.date = abtc.date
    left join btc_price on date_spine.date = btc_price.date
    left join btc_supply on date_spine.date = btc_supply.date
)

-- SOL DAT Aggregation
, sol_dat as (
    select
        date_spine.date
        , 'SOL' as token
        , coalesce(dfdv.mc, 0) + coalesce(upxi.mc, 0) + coalesce(helius_dat.mc, 0) + coalesce(forward_industries.mc, 0) + coalesce(sharps_technology.mc, 0) as mc
        , coalesce(dfdv.fully_diluted_market_cap, 0) + coalesce(upxi.fully_diluted_market_cap, 0) + coalesce(helius_dat.fully_diluted_market_cap, 0) + coalesce(forward_industries.fully_diluted_market_cap, 0) + coalesce(sharps_technology.fully_diluted_market_cap, 0) as fully_diluted_market_cap
        , coalesce(dfdv.nav, 0) + coalesce(upxi.nav, 0) + coalesce(helius_dat.nav, 0) + coalesce(forward_industries.nav, 0) + coalesce(sharps_technology.nav, 0) as nav
        , coalesce(dfdv.num_of_tokens, 0) + coalesce(upxi.num_of_tokens, 0) + coalesce(helius_dat.num_of_tokens, 0) + coalesce(forward_industries.num_of_tokens, 0) + coalesce(sharps_technology.num_of_tokens, 0) as num_of_tokens
        , coalesce(dfdv.share_volume, 0) + coalesce(upxi.share_volume, 0) + coalesce(helius_dat.share_volume, 0) + coalesce(forward_industries.share_volume, 0) + coalesce(sharps_technology.share_volume, 0) as share_volume
        , coalesce((coalesce(dfdv.mc, 0) * coalesce(dfdv.historical_volatility, 0) + coalesce(upxi.mc, 0) * coalesce(upxi.historical_volatility, 0) + coalesce(helius_dat.mc, 0) * coalesce(helius_dat.historical_volatility, 0) + coalesce(forward_industries.mc, 0) * coalesce(forward_industries.historical_volatility, 0) + coalesce(sharps_technology.mc, 0) * coalesce(sharps_technology.historical_volatility, 0)) / nullif(coalesce(dfdv.mc, 0) + coalesce(upxi.mc, 0) + coalesce(helius_dat.mc, 0) + coalesce(forward_industries.mc, 0) + coalesce(sharps_technology.mc, 0), 0), 0) as historical_volatility
        , sol_price.price as token_price
        , sol_supply.circulating_supply_native
    from date_spine
    left join dfdv on date_spine.date = dfdv.date
    left join upxi on date_spine.date = upxi.date
    left join helius_dat on date_spine.date = helius_dat.date
    left join forward_industries on date_spine.date = forward_industries.date
    left join sharps_technology on date_spine.date = sharps_technology.date
    left join sol_price on date_spine.date = sol_price.date
    left join sol_supply on date_spine.date = sol_supply.date
)

-- BNB DAT Aggregation
, bnb_dat as (
    select
        date_spine.date
        , 'BNB' as token
        , coalesce(bnc.mc, 0) as mc
        , coalesce(bnc.fully_diluted_market_cap, 0) as fully_diluted_market_cap
        , coalesce(bnc.nav, 0) as nav
        , coalesce(bnc.num_of_tokens, 0) as num_of_tokens
        , coalesce(bnc.share_volume, 0) as share_volume
        , coalesce(bnc.historical_volatility, 0) as historical_volatility
        , bnb_price.price as token_price
        , bnb_supply.circulating_supply_native
    from date_spine
    left join bnc on date_spine.date = bnc.date
    left join bnb_price on date_spine.date = bnb_price.date
    left join bnb_supply on date_spine.date = bnb_supply.date
)

-- HYPE DAT Aggregation
, hype_dat as (
    select
        date_spine.date
        , 'HYPE' as token
        , coalesce(hyperion_defi.mc, 0) + coalesce(hyperliquid_strategies.mc, 0) as mc
        , coalesce(hyperion_defi.fully_diluted_market_cap, 0) + coalesce(hyperliquid_strategies.fully_diluted_market_cap, 0) as fully_diluted_market_cap
        , coalesce(hyperion_defi.nav, 0) + coalesce(hyperliquid_strategies.nav, 0) as nav
        , coalesce(hyperion_defi.num_of_tokens, 0) + coalesce(hyperliquid_strategies.num_of_tokens, 0) as num_of_tokens
        , coalesce(hyperion_defi.share_volume, 0) + coalesce(hyperliquid_strategies.share_volume, 0) as share_volume
        , coalesce((coalesce(hyperion_defi.mc, 0) * coalesce(hyperion_defi.historical_volatility, 0) + coalesce(hyperliquid_strategies.mc, 0) * coalesce(hyperliquid_strategies.historical_volatility, 0)) / nullif(coalesce(hyperion_defi.mc, 0) + coalesce(hyperliquid_strategies.mc, 0), 0), 0) as historical_volatility
        , hype_price.price as token_price
        , hype_supply.circulating_supply_native
    from date_spine
    left join hyperion_defi on date_spine.date = hyperion_defi.date
    left join hyperliquid_strategies on date_spine.date = hyperliquid_strategies.date
    left join hype_price on date_spine.date = hype_price.date
    left join hype_supply on date_spine.date = hype_supply.date
)

-- Union all token DATs
, all_dats as (
    select * from eth_dat
    union all
    select * from btc_dat
    union all
    select * from sol_dat
    union all
    select * from bnb_dat
    union all
    select * from hype_dat
)

-- Create full date spine with all tokens (including weekends)
, date_spine_with_tokens as (
    select
        ds.date,
        t.token
    from (
        select date
        from {{ ref('dim_date_spine') }}
        where date >= '2024-01-01'
        and date < to_date(sysdate())
    ) ds
    cross join (
        select distinct token from all_dats
    ) t
)

-- Forward fill weekend data to prevent chart line breaks
, all_dats_with_weekends as (
    select
        dst.date,
        dst.token,
        last_value(case when all_dats.mc > 0 then all_dats.mc end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as mc,
        last_value(case when all_dats.fully_diluted_market_cap > 0 then all_dats.fully_diluted_market_cap end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as fully_diluted_market_cap,
        last_value(case when all_dats.nav > 0 then all_dats.nav end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as nav,
        last_value(case when all_dats.num_of_tokens > 0 then all_dats.num_of_tokens end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as num_of_tokens,
        coalesce(all_dats.share_volume, 0) as share_volume,  -- Don't forward fill volume, set to 0 on weekends
        last_value(case when all_dats.historical_volatility > 0 then all_dats.historical_volatility end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as historical_volatility,
        last_value(case when all_dats.token_price > 0 then all_dats.token_price end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as token_price,
        last_value(case when all_dats.circulating_supply_native > 0 then all_dats.circulating_supply_native end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as circulating_supply_native
    from date_spine_with_tokens dst
    left join all_dats on dst.date = all_dats.date and dst.token = all_dats.token
)

select
    date
    , token

    -- Aggregate fdm_nav = DATs Fully Diluted Market Cap / DATs NAV
    , coalesce(fully_diluted_market_cap / nullif(nav, 0), 0) as fdm_nav

    -- % of Circulating Supply held by DATs
    , coalesce(num_of_tokens / nullif(circulating_supply_native, 0), 0) as pct_supply_held_by_dats

    -- Total metrics
    , nav
    , share_volume
    , mc
    , fully_diluted_market_cap
    , num_of_tokens

    -- Volatility metrics
    , historical_volatility

    -- Supporting metrics
    , token_price
    , circulating_supply_native
from all_dats_with_weekends
where date < to_date(sysdate())  -- Always exclude today to avoid incomplete data
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}