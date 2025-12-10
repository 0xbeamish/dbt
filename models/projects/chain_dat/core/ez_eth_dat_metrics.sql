{{
    config(
        materialized="incremental",
        snowflake_warehouse="chain_dat",
        database="chain_dat",
        schema="core",
        alias="ez_eth_dat_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["dat_ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", none) %}

with date_spine as (
    select date
    from {{ ref('dim_date_spine') }}
    where date >= '2024-01-01'
    and date <= to_date(sysdate())
    and dayofweek(date) not in (0, 6)
)

, eth_price as (
    {{ get_coingecko_price_with_current_day('ethereum') }}
)

, eth_supply as (
    select
        date
        , circulating_supply_native
    from {{ ref('ez_ethereum_metrics') }}
)

, bmnr as (
    select 
        date
        , mc as bmnr_mc
        , nav as bmnr_nav
        , num_of_tokens as bmnr_num_of_tokens
        , share_volume as bmnr_share_volume
        , fully_diluted_market_cap as bmnr_fdmc
    from {{ ref('ez_bmnr_metrics') }}
)

, sbet as (
    select 
        date
        , mc as sbet_mc
        , nav as sbet_nav
        , num_of_tokens as sbet_num_of_tokens
        , share_volume as sbet_share_volume
        , fully_diluted_market_cap as sbet_fdmc
    from {{ ref('ez_sbet_metrics') }}
)

, ethz as (
    select 
        date
        , mc as ethz_mc
        , nav as ethz_nav
        , num_of_tokens as ethz_num_of_tokens
        , share_volume as ethz_share_volume
        , fully_diluted_market_cap as ethz_fdmc
    from {{ ref('ez_ethz_metrics') }}
)

, ethm as (
    select 
        date
        , mc as ethm_mc
        , nav as ethm_nav
        , num_of_tokens as ethm_num_of_tokens
        , share_volume as ethm_share_volume
        , fully_diluted_market_cap as ethm_fdmc
    from {{ ref('ez_ethm_metrics') }}
)

, btbt as (
    select 
        date
        , mc as btbt_mc
        , nav as btbt_nav
        , num_of_tokens as btbt_num_of_tokens
        , share_volume as btbt_share_volume
        , fully_diluted_market_cap as btbt_fdmc
    from {{ ref('ez_btbt_metrics') }}
)

, btcs as (
    select 
        date
        , mc as btcs_mc
        , nav as btcs_nav
        , num_of_tokens as btcs_num_of_tokens
        , share_volume as btcs_share_volume
        , fully_diluted_market_cap as btcs_fdmc
    from {{ ref('ez_btcs_metrics') }}
)

, fgnx as (
    select 
        date
        , mc as fgnx_mc
        , nav as fgnx_nav
        , num_of_tokens as fgnx_num_of_tokens
        , share_volume as fgnx_share_volume
        , fully_diluted_market_cap as fgnx_fdmc
    from {{ ref('ez_fgnexus_metrics') }}
)

, combined as (
    select
        date_spine.date
        
        -- BMNR metrics
        , bmnr.bmnr_mc
        , bmnr.bmnr_nav
        , bmnr.bmnr_num_of_tokens
        , bmnr.bmnr_share_volume
        , bmnr.bmnr_fdmc
        
        -- SBET metrics
        , sbet.sbet_mc
        , sbet.sbet_nav
        , sbet.sbet_num_of_tokens
        , sbet.sbet_share_volume
        , sbet.sbet_fdmc
        
        -- ETHZ metrics
        , ethz.ethz_mc
        , ethz.ethz_nav
        , ethz.ethz_num_of_tokens
        , ethz.ethz_share_volume
        , ethz.ethz_fdmc
        
        -- ETHM metrics
        , ethm.ethm_mc
        , ethm.ethm_nav
        , ethm.ethm_num_of_tokens
        , ethm.ethm_share_volume
        , ethm.ethm_fdmc
        
        -- BTBT metrics
        , btbt.btbt_mc
        , btbt.btbt_nav
        , btbt.btbt_num_of_tokens
        , btbt.btbt_share_volume
        , btbt.btbt_fdmc
        
        -- BTCS metrics
        , btcs.btcs_mc
        , btcs.btcs_nav
        , btcs.btcs_num_of_tokens
        , btcs.btcs_share_volume
        , btcs.btcs_fdmc
        
        -- FGNX metrics
        , fgnx.fgnx_mc
        , fgnx.fgnx_nav
        , fgnx.fgnx_num_of_tokens
        , fgnx.fgnx_share_volume
        , fgnx.fgnx_fdmc
        
        -- ETH price and supply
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

, aggregated as (
    select
        date
        
        -- Totals
        , coalesce(bmnr_mc, 0) + coalesce(sbet_mc, 0) + coalesce(ethz_mc, 0) + coalesce(ethm_mc, 0) + coalesce(btbt_mc, 0) + coalesce(btcs_mc, 0) + coalesce(fgnx_mc, 0) as mc
        , coalesce(bmnr_fdmc, 0) + coalesce(sbet_fdmc, 0) + coalesce(ethz_fdmc, 0) + coalesce(ethm_fdmc, 0) + coalesce(btbt_fdmc, 0) + coalesce(btcs_fdmc, 0) + coalesce(fgnx_fdmc, 0) as fully_diluted_market_cap
        , coalesce(bmnr_nav, 0) + coalesce(sbet_nav, 0) + coalesce(ethz_nav, 0) + coalesce(ethm_nav, 0) + coalesce(btbt_nav, 0) + coalesce(btcs_nav, 0) + coalesce(fgnx_nav, 0) as nav
        , coalesce(bmnr_num_of_tokens, 0) + coalesce(sbet_num_of_tokens, 0) + coalesce(ethz_num_of_tokens, 0) + coalesce(ethm_num_of_tokens, 0) + coalesce(btbt_num_of_tokens, 0) + coalesce(btcs_num_of_tokens, 0) + coalesce(fgnx_num_of_tokens, 0) as num_of_tokens
        , coalesce(bmnr_share_volume, 0) + coalesce(sbet_share_volume, 0) + coalesce(ethz_share_volume, 0) + coalesce(ethm_share_volume, 0) + coalesce(btbt_share_volume, 0) + coalesce(btcs_share_volume, 0) + coalesce(fgnx_share_volume, 0) as share_volume
        
        , token_price
        , circulating_supply_native
        
    from combined
)

select 
    date
    
    -- Aggregate fdm_nav = ETH DATs Fully Diluted Market Cap / ETH DATs NAV
    , coalesce(fully_diluted_market_cap / nullif(nav, 0), 0) as fdm_nav
    
    -- % of ETH Circulating Supply held by DATs
    , coalesce(num_of_tokens / nullif(circulating_supply_native, 0), 0) as pct_supply_held_by_dats
    
    -- Total metrics
    , nav
    , share_volume
    , mc
    , fully_diluted_market_cap
    , num_of_tokens
    
    -- Supporting metrics
    , token_price
    , circulating_supply_native
    
    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from aggregated
where true
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}