{{
    config(
        materialized="incremental",
        snowflake_warehouse="chain_dat",
        database="chain_dat",
        schema="core",
        alias="ez_bnb_dat_metrics",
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

, bnb_price as (
    {{ get_coingecko_price_with_current_day('binancecoin') }}
)

, bnb_supply as (
    select
        date
        , circulating_supply_native
    from {{ ref('ez_bsc_metrics') }}
)

, bnc as (
    select 
        date
        , mc as bnc_mc
        , nav as bnc_nav
        , num_of_tokens as bnc_num_of_tokens
        , share_volume as bnc_share_volume
        , fully_diluted_market_cap as bnc_fdmc
    from {{ ref('ez_bnc_metrics') }}
)

, combined as (
    select
        date_spine.date
        
        -- BNC metrics
        , bnc.bnc_mc
        , bnc.bnc_nav
        , bnc.bnc_num_of_tokens
        , bnc.bnc_share_volume
        , bnc.bnc_fdmc
        
        -- BNB price and supply
        , bnb_price.price as token_price
        , bnb_supply.circulating_supply_native
        
    from date_spine
    left join bnc on date_spine.date = bnc.date
    left join bnb_price on date_spine.date = bnb_price.date
    left join bnb_supply on date_spine.date = bnb_supply.date
)

, aggregated as (
    select
        date
        
        -- Totals
        , coalesce(bnc_mc, 0) as mc
        , coalesce(bnc_fdmc, 0) as fully_diluted_market_cap
        , coalesce(bnc_nav, 0) as nav
        , coalesce(bnc_num_of_tokens, 0) as num_of_tokens
        , coalesce(bnc_share_volume, 0) as share_volume
        
        , token_price
        , circulating_supply_native
        
    from combined
)

select 
    date
    
    -- Aggregate fdm_nav = BNB DATs Fully Diluted Market Cap / BNB DATs NAV
    , coalesce(fully_diluted_market_cap / nullif(nav, 0), 0) as fdm_nav
    
    -- % of BNB Circulating Supply held by DATs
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