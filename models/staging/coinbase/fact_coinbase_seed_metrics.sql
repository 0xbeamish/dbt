{{ 
    config(
        materialized="table",
        snowflake_warehouse="COINBASE"
    )
}}

with coinbase_non_gaap_metrics as (
    select
        date(date) as date
        , consumer_trading_volume_b * 1000000000 as consumer_trading_volume
        , institutional_trading_volume_b * 1000000000 as institutional_trading_volume
        , consumer_revenue * 1000 as consumer_revenue
        , institutional_revenue * 1000 as institutional_revenue
        , market_cap_on_coinbase * 1000000000 as market_cap_on_coinbase
        , market_cap_off_platform * 1000000000 as market_cap_off_platform
        , percentage_of_mc_on_platform as percentage_of_mc_on_platform
        , total_market_cap * 1000000000 as total_market_cap
        , usdc_on_platform_m * 1000000 as usdc_on_platform_m
        , usdc_off_platform_m * 1000000 as usdc_off_platform_m
        , coinbase_stablecoin_revenue * 1000000 as coinbase_stablecoin_revenue
        , coinbase_stablecoin_percentage as coinbase_stablecoin_percentage
    from {{ ref("coinbase_non_gaap_metrics") }}
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date between (select min(date) from coinbase_non_gaap_metrics) and to_date(sysdate())
)
, spine_joined as (
    select
        ds.date
        , m.consumer_trading_volume
        , m.institutional_trading_volume
        , m.consumer_revenue
        , m.institutional_revenue
        , m.market_cap_on_coinbase
        , m.market_cap_off_platform
        , m.percentage_of_mc_on_platform
        , m.total_market_cap
        , m.usdc_on_platform_m
        , m.usdc_off_platform_m
        , m.coinbase_stablecoin_revenue
        , m.coinbase_stablecoin_percentage
    from date_spine ds
    left join coinbase_non_gaap_metrics m
        on m.date = ds.date
)
, backfill_columns as (
    select
        date
        , first_value(consumer_trading_volume ignore nulls)
            over (order by date rows between current row and unbounded following)
            as consumer_trading_volume
        , first_value(institutional_trading_volume ignore nulls)
            over (order by date rows between current row and unbounded following)
            as institutional_trading_volume
        , first_value(consumer_revenue ignore nulls)
            over (order by date rows between current row and unbounded following)
            as consumer_revenue
        , first_value(institutional_revenue ignore nulls)
            over (order by date rows between current row and unbounded following)
            as institutional_revenue
        , first_value(market_cap_on_coinbase ignore nulls)
            over (order by date rows between current row and unbounded following)
            as market_cap_on_coinbase
        , first_value(market_cap_off_platform ignore nulls)
            over (order by date rows between current row and unbounded following)
            as market_cap_off_platform
        , first_value(percentage_of_mc_on_platform ignore nulls)
            over (order by date rows between current row and unbounded following)
            as percentage_of_mc_on_platform
        , first_value(total_market_cap ignore nulls)
            over (order by date rows between current row and unbounded following)
            as total_market_cap
        , first_value(usdc_on_platform_m ignore nulls)
            over (order by date rows between current row and unbounded following)
            as usdc_on_platform_m
        , first_value(usdc_off_platform_m ignore nulls)
            over (order by date rows between current row and unbounded following)
            as usdc_off_platform_m
        , first_value(usdc_on_platform_m + usdc_off_platform_m ignore nulls)
            over (order by date rows between current row and unbounded following)
            as total_usdc
        , first_value(coinbase_stablecoin_revenue ignore nulls)
            over (order by date rows between current row and unbounded following)
            as coinbase_stablecoin_revenue
        , first_value(coinbase_stablecoin_percentage ignore nulls)
            over (order by date rows between current row and unbounded following)
            as coinbase_stablecoin_percentage
    from spine_joined
)
select *
from backfill_columns
order by date