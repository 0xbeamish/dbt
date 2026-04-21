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
        group="dat_ez_metrics",
        tags=["dat_ez_metrics", "ai_agent_enabled", "production"],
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
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_bmnr_metrics') }}
)

, sbet as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_sbet_metrics') }}
)

, ethz as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_ethz_metrics') }}
)

, ethm as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_ethm_metrics') }}
)

, btbt as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_btbt_metrics') }}
)

, btcs as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_btcs_metrics') }}
)

, fgnx as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_fgnexus_metrics') }}
)

-- BTC DAT CTEs
, microstrategy as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_microstrategy_metrics') }}
)

, metaplanet as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_metaplanet_metrics') }}
)

, xxi as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_xxi_metrics') }}
)

, bstr as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_bstr_metrics') }}
)

, naka as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_naka_metrics') }}
)

, abtc as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_abtc_metrics') }}
)

, mara as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_mara_metrics') }}
)

, asst as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_asst_metrics') }}
)

-- SOL DAT CTEs
, dfdv as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_dfdv_metrics') }}
)

, upxi as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_upxi_metrics') }}
)

, helius_dat as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_helius_dat_metrics') }}
)

, forward_industries as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_forward_industries_metrics') }}
)

, sharps_technology as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_sharps_technology_metrics') }}
)

-- BNB DAT CTEs
, bnc as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_bnc_metrics') }}
)

-- HYPE DAT CTEs
, hyperion_defi as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_hyperion_defi_metrics') }}
)

, hyperliquid_strategies as (
    select date, eq_market_cap, eq_nav, eq_num_of_tokens, eq_share_volume, eq_fully_diluted_market_cap, eq_historical_volatility
    from {{ ref('ez_hyperliquid_strategies_metrics') }}
)

-- ETH DAT Aggregation
, eth_dat as (
    select
        date_spine.date
        , 'ETH' as token
        , coalesce(bmnr.eq_market_cap, 0) + coalesce(sbet.eq_market_cap, 0) + coalesce(ethz.eq_market_cap, 0) + coalesce(ethm.eq_market_cap, 0) + coalesce(btbt.eq_market_cap, 0) + coalesce(btcs.eq_market_cap, 0) + coalesce(fgnx.eq_market_cap, 0) as eq_market_cap
        , coalesce(bmnr.eq_fully_diluted_market_cap, 0) + coalesce(sbet.eq_fully_diluted_market_cap, 0) + coalesce(ethz.eq_fully_diluted_market_cap, 0) + coalesce(ethm.eq_fully_diluted_market_cap, 0) + coalesce(btbt.eq_fully_diluted_market_cap, 0) + coalesce(btcs.eq_fully_diluted_market_cap, 0) + coalesce(fgnx.eq_fully_diluted_market_cap, 0) as eq_fully_diluted_market_cap
        , coalesce(bmnr.eq_nav, 0) + coalesce(sbet.eq_nav, 0) + coalesce(ethz.eq_nav, 0) + coalesce(ethm.eq_nav, 0) + coalesce(btbt.eq_nav, 0) + coalesce(btcs.eq_nav, 0) + coalesce(fgnx.eq_nav, 0) as eq_nav
        , coalesce(bmnr.eq_num_of_tokens, 0) + coalesce(sbet.eq_num_of_tokens, 0) + coalesce(ethz.eq_num_of_tokens, 0) + coalesce(ethm.eq_num_of_tokens, 0) + coalesce(btbt.eq_num_of_tokens, 0) + coalesce(btcs.eq_num_of_tokens, 0) + coalesce(fgnx.eq_num_of_tokens, 0) as eq_num_of_tokens
        , coalesce(bmnr.eq_share_volume, 0) + coalesce(sbet.eq_share_volume, 0) + coalesce(ethz.eq_share_volume, 0) + coalesce(ethm.eq_share_volume, 0) + coalesce(btbt.eq_share_volume, 0) + coalesce(btcs.eq_share_volume, 0) + coalesce(fgnx.eq_share_volume, 0) as eq_share_volume
        , coalesce((coalesce(bmnr.eq_market_cap, 0) * coalesce(bmnr.eq_historical_volatility, 0) + coalesce(sbet.eq_market_cap, 0) * coalesce(sbet.eq_historical_volatility, 0) + coalesce(ethz.eq_market_cap, 0) * coalesce(ethz.eq_historical_volatility, 0) + coalesce(ethm.eq_market_cap, 0) * coalesce(ethm.eq_historical_volatility, 0) + coalesce(btbt.eq_market_cap, 0) * coalesce(btbt.eq_historical_volatility, 0) + coalesce(btcs.eq_market_cap, 0) * coalesce(btcs.eq_historical_volatility, 0) + coalesce(fgnx.eq_market_cap, 0) * coalesce(fgnx.eq_historical_volatility, 0)) / nullif(coalesce(bmnr.eq_market_cap, 0) + coalesce(sbet.eq_market_cap, 0) + coalesce(ethz.eq_market_cap, 0) + coalesce(ethm.eq_market_cap, 0) + coalesce(btbt.eq_market_cap, 0) + coalesce(btcs.eq_market_cap, 0) + coalesce(fgnx.eq_market_cap, 0), 0), 0) as eq_historical_volatility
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
        , coalesce(microstrategy.eq_market_cap, 0) + coalesce(metaplanet.eq_market_cap, 0) + coalesce(xxi.eq_market_cap, 0) + coalesce(bstr.eq_market_cap, 0) + coalesce(naka.eq_market_cap, 0) + coalesce(abtc.eq_market_cap, 0) + coalesce(mara.eq_market_cap, 0) + coalesce(asst.eq_market_cap, 0) as eq_market_cap
        , coalesce(microstrategy.eq_fully_diluted_market_cap, 0) + coalesce(metaplanet.eq_fully_diluted_market_cap, 0) + coalesce(xxi.eq_fully_diluted_market_cap, 0) + coalesce(bstr.eq_fully_diluted_market_cap, 0) + coalesce(naka.eq_fully_diluted_market_cap, 0) + coalesce(abtc.eq_fully_diluted_market_cap, 0) + coalesce(mara.eq_fully_diluted_market_cap, 0) + coalesce(asst.eq_fully_diluted_market_cap, 0) as eq_fully_diluted_market_cap
        , coalesce(microstrategy.eq_nav, 0) + coalesce(metaplanet.eq_nav, 0) + coalesce(xxi.eq_nav, 0) + coalesce(bstr.eq_nav, 0) + coalesce(naka.eq_nav, 0) + coalesce(abtc.eq_nav, 0) + coalesce(mara.eq_nav, 0) + coalesce(asst.eq_nav, 0) as eq_nav
        , coalesce(microstrategy.eq_num_of_tokens, 0) + coalesce(metaplanet.eq_num_of_tokens, 0) + coalesce(xxi.eq_num_of_tokens, 0) + coalesce(bstr.eq_num_of_tokens, 0) + coalesce(naka.eq_num_of_tokens, 0) + coalesce(abtc.eq_num_of_tokens, 0) + coalesce(mara.eq_num_of_tokens, 0) + coalesce(asst.eq_num_of_tokens, 0) as eq_num_of_tokens
        , coalesce(microstrategy.eq_share_volume, 0) + coalesce(metaplanet.eq_share_volume, 0) + coalesce(xxi.eq_share_volume, 0) + coalesce(bstr.eq_share_volume, 0) + coalesce(naka.eq_share_volume, 0) + coalesce(abtc.eq_share_volume, 0) + coalesce(mara.eq_share_volume, 0) + coalesce(asst.eq_share_volume, 0) as eq_share_volume
        , coalesce((coalesce(microstrategy.eq_market_cap, 0) * coalesce(microstrategy.eq_historical_volatility, 0) + coalesce(metaplanet.eq_market_cap, 0) * coalesce(metaplanet.eq_historical_volatility, 0) + coalesce(xxi.eq_market_cap, 0) * coalesce(xxi.eq_historical_volatility, 0) + coalesce(bstr.eq_market_cap, 0) * coalesce(bstr.eq_historical_volatility, 0) + coalesce(naka.eq_market_cap, 0) * coalesce(naka.eq_historical_volatility, 0) + coalesce(abtc.eq_market_cap, 0) * coalesce(abtc.eq_historical_volatility, 0) + coalesce(mara.eq_market_cap, 0) * coalesce(mara.eq_historical_volatility, 0) + coalesce(asst.eq_market_cap, 0) * coalesce(asst.eq_historical_volatility, 0)) / nullif(coalesce(microstrategy.eq_market_cap, 0) + coalesce(metaplanet.eq_market_cap, 0) + coalesce(xxi.eq_market_cap, 0) + coalesce(bstr.eq_market_cap, 0) + coalesce(naka.eq_market_cap, 0) + coalesce(abtc.eq_market_cap, 0) + coalesce(mara.eq_market_cap, 0) + coalesce(asst.eq_market_cap, 0), 0), 0) as eq_historical_volatility
        , btc_price.price as token_price
        , btc_supply.circulating_supply_native
    from date_spine
    left join microstrategy on date_spine.date = microstrategy.date
    left join metaplanet on date_spine.date = metaplanet.date
    left join xxi on date_spine.date = xxi.date
    left join bstr on date_spine.date = bstr.date
    left join naka on date_spine.date = naka.date
    left join abtc on date_spine.date = abtc.date
    left join mara on date_spine.date = mara.date
    left join asst on date_spine.date = asst.date
    left join btc_price on date_spine.date = btc_price.date
    left join btc_supply on date_spine.date = btc_supply.date
)

-- SOL DAT Aggregation
, sol_dat as (
    select
        date_spine.date
        , 'SOL' as token
        , coalesce(dfdv.eq_market_cap, 0) + coalesce(upxi.eq_market_cap, 0) + coalesce(helius_dat.eq_market_cap, 0) + coalesce(forward_industries.eq_market_cap, 0) + coalesce(sharps_technology.eq_market_cap, 0) as eq_market_cap
        , coalesce(dfdv.eq_fully_diluted_market_cap, 0) + coalesce(upxi.eq_fully_diluted_market_cap, 0) + coalesce(helius_dat.eq_fully_diluted_market_cap, 0) + coalesce(forward_industries.eq_fully_diluted_market_cap, 0) + coalesce(sharps_technology.eq_fully_diluted_market_cap, 0) as eq_fully_diluted_market_cap
        , coalesce(dfdv.eq_nav, 0) + coalesce(upxi.eq_nav, 0) + coalesce(helius_dat.eq_nav, 0) + coalesce(forward_industries.eq_nav, 0) + coalesce(sharps_technology.eq_nav, 0) as eq_nav
        , coalesce(dfdv.eq_num_of_tokens, 0) + coalesce(upxi.eq_num_of_tokens, 0) + coalesce(helius_dat.eq_num_of_tokens, 0) + coalesce(forward_industries.eq_num_of_tokens, 0) + coalesce(sharps_technology.eq_num_of_tokens, 0) as eq_num_of_tokens
        , coalesce(dfdv.eq_share_volume, 0) + coalesce(upxi.eq_share_volume, 0) + coalesce(helius_dat.eq_share_volume, 0) + coalesce(forward_industries.eq_share_volume, 0) + coalesce(sharps_technology.eq_share_volume, 0) as eq_share_volume
        , coalesce((coalesce(dfdv.eq_market_cap, 0) * coalesce(dfdv.eq_historical_volatility, 0) + coalesce(upxi.eq_market_cap, 0) * coalesce(upxi.eq_historical_volatility, 0) + coalesce(helius_dat.eq_market_cap, 0) * coalesce(helius_dat.eq_historical_volatility, 0) + coalesce(forward_industries.eq_market_cap, 0) * coalesce(forward_industries.eq_historical_volatility, 0) + coalesce(sharps_technology.eq_market_cap, 0) * coalesce(sharps_technology.eq_historical_volatility, 0)) / nullif(coalesce(dfdv.eq_market_cap, 0) + coalesce(upxi.eq_market_cap, 0) + coalesce(helius_dat.eq_market_cap, 0) + coalesce(forward_industries.eq_market_cap, 0) + coalesce(sharps_technology.eq_market_cap, 0), 0), 0) as eq_historical_volatility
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
        , coalesce(bnc.eq_market_cap, 0) as eq_market_cap
        , coalesce(bnc.eq_fully_diluted_market_cap, 0) as eq_fully_diluted_market_cap
        , coalesce(bnc.eq_nav, 0) as eq_nav
        , coalesce(bnc.eq_num_of_tokens, 0) as eq_num_of_tokens
        , coalesce(bnc.eq_share_volume, 0) as eq_share_volume
        , coalesce(bnc.eq_historical_volatility, 0) as eq_historical_volatility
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
        , coalesce(hyperion_defi.eq_market_cap, 0) + coalesce(hyperliquid_strategies.eq_market_cap, 0) as eq_market_cap
        , coalesce(hyperion_defi.eq_fully_diluted_market_cap, 0) + coalesce(hyperliquid_strategies.eq_fully_diluted_market_cap, 0) as eq_fully_diluted_market_cap
        , coalesce(hyperion_defi.eq_nav, 0) + coalesce(hyperliquid_strategies.eq_nav, 0) as eq_nav
        , coalesce(hyperion_defi.eq_num_of_tokens, 0) + coalesce(hyperliquid_strategies.eq_num_of_tokens, 0) as eq_num_of_tokens
        , coalesce(hyperion_defi.eq_share_volume, 0) + coalesce(hyperliquid_strategies.eq_share_volume, 0) as eq_share_volume
        , coalesce((coalesce(hyperion_defi.eq_market_cap, 0) * coalesce(hyperion_defi.eq_historical_volatility, 0) + coalesce(hyperliquid_strategies.eq_market_cap, 0) * coalesce(hyperliquid_strategies.eq_historical_volatility, 0)) / nullif(coalesce(hyperion_defi.eq_market_cap, 0) + coalesce(hyperliquid_strategies.eq_market_cap, 0), 0), 0) as eq_historical_volatility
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
        last_value(case when all_dats.eq_market_cap > 0 then all_dats.eq_market_cap end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as eq_market_cap,
        last_value(case when all_dats.eq_fully_diluted_market_cap > 0 then all_dats.eq_fully_diluted_market_cap end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as eq_fully_diluted_market_cap,
        last_value(case when all_dats.eq_nav > 0 then all_dats.eq_nav end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as eq_nav,
        last_value(case when all_dats.eq_num_of_tokens > 0 then all_dats.eq_num_of_tokens end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as eq_num_of_tokens,
        coalesce(all_dats.eq_share_volume, 0) as eq_share_volume,  -- Don't forward fill volume, set to 0 on weekends
        last_value(case when all_dats.eq_historical_volatility > 0 then all_dats.eq_historical_volatility end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as eq_historical_volatility,
        last_value(case when all_dats.token_price > 0 then all_dats.token_price end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as token_price,
        last_value(case when all_dats.circulating_supply_native > 0 then all_dats.circulating_supply_native end) ignore nulls over (partition by dst.token order by dst.date rows between unbounded preceding and current row) as circulating_supply_native
    from date_spine_with_tokens dst
    left join all_dats on dst.date = all_dats.date and dst.token = all_dats.token
)

select
    date
    , token

    -- Aggregate fdm_nav = DATs Fully Diluted Market Cap / DATs NAV
    , coalesce(eq_fully_diluted_market_cap / nullif(eq_nav, 0), 0) as eq_fdm_nav

    -- % of Circulating Supply held by DATs
    , coalesce(eq_num_of_tokens / nullif(circulating_supply_native, 0), 0) as pct_supply_held_by_dats

    -- Total metrics
    , eq_nav
    , eq_share_volume
    , eq_market_cap
    , eq_fully_diluted_market_cap
    , eq_num_of_tokens

    -- Volatility metrics
    , eq_historical_volatility

    -- Supporting metrics
    , token_price
    , circulating_supply_native
from all_dats_with_weekends
where date < to_date(sysdate())  -- Always exclude today to avoid incomplete data
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=14) }}