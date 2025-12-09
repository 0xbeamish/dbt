{{
    config(
        materialized="incremental",
        snowflake_warehouse="chain_dat",
        database="chain_dat",
        schema="core",
        alias="ez_sol_dat_metrics",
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

, sol_price as (
    {{ get_coingecko_price_with_current_day('solana') }}
)

, sol_supply as (
    select
        date
        , circulating_supply as circulating_supply_native
    from {{ ref('fact_solana_supply_data') }}
)

, dfdv as (
    select 
        date
        , mc as dfdv_mc
        , nav as dfdv_nav
        , num_of_tokens as dfdv_num_of_tokens
        , share_volume as dfdv_share_volume
        , fully_diluted_market_cap as dfdv_fdmc
    from {{ ref('ez_dfdv_metrics') }}
)

, upxi as (
    select 
        date
        , mc as upxi_mc
        , nav as upxi_nav
        , num_of_tokens as upxi_num_of_tokens
        , share_volume as upxi_share_volume
        , fully_diluted_market_cap as upxi_fdmc
    from {{ ref('ez_upxi_metrics') }}
)

, helius_dat as (
    select 
        date
        , mc as helius_dat_mc
        , nav as helius_dat_nav
        , num_of_tokens as helius_dat_num_of_tokens
        , share_volume as helius_dat_share_volume
        , fully_diluted_market_cap as helius_dat_fdmc
    from {{ ref('ez_helius_dat_metrics') }}
)

, forward_industries as (
    select 
        date
        , mc as forward_industries_mc
        , nav as forward_industries_nav
        , num_of_tokens as forward_industries_num_of_tokens
        , share_volume as forward_industries_share_volume
        , fully_diluted_market_cap as forward_industries_fdmc
    from {{ ref('ez_forward_industries_metrics') }}
)

, sharps_technology as (
    select 
        date
        , mc as sharps_technology_mc
        , nav as sharps_technology_nav
        , num_of_tokens as sharps_technology_num_of_tokens
        , share_volume as sharps_technology_share_volume
        , fully_diluted_market_cap as sharps_technology_fdmc
    from {{ ref('ez_sharps_technology_metrics') }}
)

, combined as (
    select
        date_spine.date
        
        -- DFDV metrics
        , dfdv.dfdv_mc
        , dfdv.dfdv_nav
        , dfdv.dfdv_num_of_tokens
        , dfdv.dfdv_share_volume
        , dfdv.dfdv_fdmc
        
        -- UPXI metrics
        , upxi.upxi_mc
        , upxi.upxi_nav
        , upxi.upxi_num_of_tokens
        , upxi.upxi_share_volume
        , upxi.upxi_fdmc
        
        -- Helius DAT metrics
        , helius_dat.helius_dat_mc
        , helius_dat.helius_dat_nav
        , helius_dat.helius_dat_num_of_tokens
        , helius_dat.helius_dat_share_volume
        , helius_dat.helius_dat_fdmc
        
        -- Forward Industries metrics
        , forward_industries.forward_industries_mc
        , forward_industries.forward_industries_nav
        , forward_industries.forward_industries_num_of_tokens
        , forward_industries.forward_industries_share_volume
        , forward_industries.forward_industries_fdmc
        
        -- Sharps Technology metrics
        , sharps_technology.sharps_technology_mc
        , sharps_technology.sharps_technology_nav
        , sharps_technology.sharps_technology_num_of_tokens
        , sharps_technology.sharps_technology_share_volume
        , sharps_technology.sharps_technology_fdmc
        
        -- SOL price and supply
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

, aggregated as (
    select
        date
        
        -- Totals
        , coalesce(dfdv_mc, 0) + coalesce(upxi_mc, 0) + coalesce(helius_dat_mc, 0) + coalesce(forward_industries_mc, 0) + coalesce(sharps_technology_mc, 0) as mc
        , coalesce(dfdv_fdmc, 0) + coalesce(upxi_fdmc, 0) + coalesce(helius_dat_fdmc, 0) + coalesce(forward_industries_fdmc, 0) + coalesce(sharps_technology_fdmc, 0) as fully_diluted_market_cap
        , coalesce(dfdv_nav, 0) + coalesce(upxi_nav, 0) + coalesce(helius_dat_nav, 0) + coalesce(forward_industries_nav, 0) + coalesce(sharps_technology_nav, 0) as nav
        , coalesce(dfdv_num_of_tokens, 0) + coalesce(upxi_num_of_tokens, 0) + coalesce(helius_dat_num_of_tokens, 0) + coalesce(forward_industries_num_of_tokens, 0) + coalesce(sharps_technology_num_of_tokens, 0) as num_of_tokens
        , coalesce(dfdv_share_volume, 0) + coalesce(upxi_share_volume, 0) + coalesce(helius_dat_share_volume, 0) + coalesce(forward_industries_share_volume, 0) + coalesce(sharps_technology_share_volume, 0) as share_volume
        
        , token_price
        , circulating_supply_native
        
    from combined
)

select 
    date
    
    -- Aggregate fdm_nav = SOL DATs Fully Diluted Market Cap / SOL DATs NAV
    , coalesce(fully_diluted_market_cap / nullif(nav, 0), 0) as fdm_nav
    
    -- % of SOL Circulating Supply held by DATs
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