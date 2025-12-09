{{
    config(
        materialized="incremental",
        snowflake_warehouse="chain_dat",
        database="chain_dat",
        schema="core",
        alias="ez_hype_dat_metrics",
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

, hype_price as (
    {{ get_coingecko_price_with_current_day('hyperliquid') }}
)

, hype_supply as (
    select
        date
        , circulating_supply_native
    from {{ ref('fact_hyperliquid_supply_data') }}
)

, hyperion_defi as (
    select 
        date
        , mc as hyperion_defi_mc
        , nav as hyperion_defi_nav
        , num_of_tokens as hyperion_defi_num_of_tokens
        , share_volume as hyperion_defi_share_volume
        , fully_diluted_market_cap as hyperion_defi_fdmc
    from {{ ref('ez_hyperion_defi_metrics') }}
)

, hyperliquid_strategies as (
    select 
        date
        , mc as hyperliquid_strategies_mc
        , nav as hyperliquid_strategies_nav
        , num_of_tokens as hyperliquid_strategies_num_of_tokens
        , share_volume as hyperliquid_strategies_share_volume
        , fully_diluted_market_cap as hyperliquid_strategies_fdmc
    from {{ ref('ez_hyperliquid_strategies_metrics') }}
)

, combined as (
    select
        date_spine.date
        
        -- Hyperion Defi metrics
        , hyperion_defi.hyperion_defi_mc
        , hyperion_defi.hyperion_defi_nav
        , hyperion_defi.hyperion_defi_num_of_tokens
        , hyperion_defi.hyperion_defi_share_volume
        , hyperion_defi.hyperion_defi_fdmc
        
        -- Hyperliquid Strategies metrics
        , hyperliquid_strategies.hyperliquid_strategies_mc
        , hyperliquid_strategies.hyperliquid_strategies_nav
        , hyperliquid_strategies.hyperliquid_strategies_num_of_tokens
        , hyperliquid_strategies.hyperliquid_strategies_share_volume
        , hyperliquid_strategies.hyperliquid_strategies_fdmc
        
        -- HYPE price and supply
        , hype_price.price as token_price
        , hype_supply.circulating_supply_native
        
    from date_spine
    left join hyperion_defi on date_spine.date = hyperion_defi.date
    left join hyperliquid_strategies on date_spine.date = hyperliquid_strategies.date
    left join hype_price on date_spine.date = hype_price.date
    left join hype_supply on date_spine.date = hype_supply.date
)

, aggregated as (
    select
        date
        
        -- Totals
        , coalesce(hyperion_defi_mc, 0) + coalesce(hyperliquid_strategies_mc, 0) as mc
        , coalesce(hyperion_defi_fdmc, 0) + coalesce(hyperliquid_strategies_fdmc, 0) as fully_diluted_market_cap
        , coalesce(hyperion_defi_nav, 0) + coalesce(hyperliquid_strategies_nav, 0) as nav
        , coalesce(hyperion_defi_num_of_tokens, 0) + coalesce(hyperliquid_strategies_num_of_tokens, 0) as num_of_tokens
        , coalesce(hyperion_defi_share_volume, 0) + coalesce(hyperliquid_strategies_share_volume, 0) as share_volume
        
        , token_price
        , circulating_supply_native
        
    from combined
)

select 
    date
    
    -- Aggregate fdm_nav = HYPE DATs Fully Diluted Market Cap / HYPE DATs NAV
    , coalesce(fully_diluted_market_cap / nullif(nav, 0), 0) as fdm_nav
    
    -- % of HYPE Circulating Supply held by DATs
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