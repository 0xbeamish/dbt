{{
    config(
        materialized="incremental",
        snowflake_warehouse="chain_dat",
        database="chain_dat",
        schema="core",
        alias="ez_btc_dat_metrics",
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

, btc_price as (
    {{ get_coingecko_price_with_current_day('bitcoin') }}
)

, microstrategy as (
    select 
        date
        , mc as microstrategy_mc
        , nav as microstrategy_nav
        , num_of_tokens as microstrategy_num_of_tokens
        , share_volume as microstrategy_share_volume
        , fully_diluted_market_cap as microstrategy_fdmc
    from {{ ref('ez_microstrategy_metrics') }}
)

, metaplanet as (
    select 
        date
        , mc as metaplanet_mc
        , nav as metaplanet_nav
        , num_of_tokens as metaplanet_num_of_tokens
        , share_volume as metaplanet_share_volume
        , fully_diluted_market_cap as metaplanet_fdmc
    from {{ ref('ez_metaplanet_metrics') }}
)

, cep as (
    select 
        date
        , mc as cep_mc
        , nav as cep_nav
        , num_of_tokens as cep_num_of_tokens
        , share_volume as cep_share_volume
        , fully_diluted_market_cap as cep_fdmc
    from {{ ref('ez_cep_metrics') }}
)

, bstr as (
    select 
        date
        , mc as bstr_mc
        , nav as bstr_nav
        , num_of_tokens as bstr_num_of_tokens
        , share_volume as bstr_share_volume
        , fully_diluted_market_cap as bstr_fdmc
    from {{ ref('ez_bstr_metrics') }}
)

, naka as (
    select 
        date
        , mc as naka_mc
        , nav as naka_nav
        , num_of_tokens as naka_num_of_tokens
        , share_volume as naka_share_volume
        , fully_diluted_market_cap as naka_fdmc
    from {{ ref('ez_naka_metrics') }}
)

, combined as (
    select
        date_spine.date
        
        -- MicroStrategy metrics
        , microstrategy.microstrategy_mc
        , microstrategy.microstrategy_nav
        , microstrategy.microstrategy_num_of_tokens
        , microstrategy.microstrategy_share_volume
        , microstrategy.microstrategy_fdmc
        
        -- Metaplanet metrics
        , metaplanet.metaplanet_mc
        , metaplanet.metaplanet_nav
        , metaplanet.metaplanet_num_of_tokens
        , metaplanet.metaplanet_share_volume
        , metaplanet.metaplanet_fdmc
        
        -- CEP metrics
        , cep.cep_mc
        , cep.cep_nav
        , cep.cep_num_of_tokens
        , cep.cep_share_volume
        , cep.cep_fdmc
        
        -- BSTR metrics
        , bstr.bstr_mc
        , bstr.bstr_nav
        , bstr.bstr_num_of_tokens
        , bstr.bstr_share_volume
        , bstr.bstr_fdmc
        
        -- NAKA metrics
        , naka.naka_mc
        , naka.naka_nav
        , naka.naka_num_of_tokens
        , naka.naka_share_volume
        , naka.naka_fdmc
        
        -- BTC price and max supply
        , btc_price.price as token_price
        , 21000000 as max_supply_native
        
    from date_spine
    left join microstrategy on date_spine.date = microstrategy.date
    left join metaplanet on date_spine.date = metaplanet.date
    left join cep on date_spine.date = cep.date
    left join bstr on date_spine.date = bstr.date
    left join naka on date_spine.date = naka.date
    left join btc_price on date_spine.date = btc_price.date
)

, aggregated as (
    select
        date
        
        -- Totals
        , coalesce(microstrategy_mc, 0) + coalesce(metaplanet_mc, 0) + coalesce(cep_mc, 0) + coalesce(bstr_mc, 0) + coalesce(naka_mc, 0) as mc
        , coalesce(microstrategy_fdmc, 0) + coalesce(metaplanet_fdmc, 0) + coalesce(cep_fdmc, 0) + coalesce(bstr_fdmc, 0) + coalesce(naka_fdmc, 0) as fully_diluted_market_cap
        , coalesce(microstrategy_nav, 0) + coalesce(metaplanet_nav, 0) + coalesce(cep_nav, 0) + coalesce(bstr_nav, 0) + coalesce(naka_nav, 0) as nav
        , coalesce(microstrategy_num_of_tokens, 0) + coalesce(metaplanet_num_of_tokens, 0) + coalesce(cep_num_of_tokens, 0) + coalesce(bstr_num_of_tokens, 0) + coalesce(naka_num_of_tokens, 0) as num_of_tokens
        , coalesce(microstrategy_share_volume, 0) + coalesce(metaplanet_share_volume, 0) + coalesce(cep_share_volume, 0) + coalesce(bstr_share_volume, 0) + coalesce(naka_share_volume, 0) as share_volume
        
        , token_price
        , max_supply_native
        
    from combined
)

select 
    date
    
    -- Aggregate fdm_nav = BTC DATs Fully Diluted Market Cap / BTC DATs NAV
    , coalesce(fully_diluted_market_cap / nullif(nav, 0), 0) as fdm_nav
    
    -- % of BTC Max Supply held by DATs
    , coalesce(num_of_tokens / nullif(max_supply_native, 0), 0) as pct_supply_held_by_dats
    
    -- Total metrics
    , nav
    , share_volume
    , mc
    , fully_diluted_market_cap
    , num_of_tokens
    
    -- Supporting metrics
    , token_price
    , max_supply_native
    
    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from aggregated
where true
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}