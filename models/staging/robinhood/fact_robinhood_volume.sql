{{ 
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD"
    )
}}

with manual_trading_volume_monthly as (
    select
        date
        , equity_trading_volume_b_usd
        , crypto_robinhood_app_trading_volume_b_usd
        , crypto_bitstamp_exchange_trading_volume_b_usd
        , options_contracts_trading_volume_m
    from values
        ('2024-07-01'::date, 104.4, 5.3, null, 160.5),
        ('2024-08-01'::date, 96.2, 5.4, null, 146.9),
        ('2024-09-01'::date, 85.5, 3.7, null, 136.1),
        ('2024-10-01'::date, 126.4, 5.6, null, 158.0),
        ('2024-11-01'::date, 147.1, 35.2, null, 155.5),
        ('2024-12-01'::date, 149.8, 30.2, null, 163.7),
        ('2025-01-01'::date, 144.7, 20.4, null, 166.6),
        ('2025-02-01'::date, 142.9, 14.4, null, 165.6),
        ('2025-03-01'::date, 125.6, 11.3, null, 167.9),
        ('2025-04-01'::date, 157.8, 8.6, null, 167.5),
        ('2025-05-01'::date, 180.5, 11.7, null, 179.8),
        ('2025-06-01'::date, 179.1, 8.0, 6.7, 168.1),
        ('2025-07-01'::date, 209.1, 16.8, 11.9, 195.8),
        ('2025-08-01'::date, 199.2, 13.7, 14.4, 195.5),
        ('2025-09-01'::date, 238.8, 9.3, 14.2, 218.8),
        ('2025-10-01'::date, 320.1, 13.9, 18.6, 266.7),
        ('2025-11-01'::date, 201.5, 12.0, 16.6, 193.2)
  as m(date, equity_trading_volume_b_usd, crypto_robinhood_app_trading_volume_b_usd, crypto_bitstamp_exchange_trading_volume_b_usd, options_contracts_trading_volume_m)
)

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= (select min(date) from manual_trading_volume_monthly)
    and date <= to_date(sysdate())
)

, volume_with_gaps as (
    select
        ds.date
        , mm.equity_trading_volume_b_usd * 1000000000 as equity_trading_volume_b_usd
        , mm.crypto_robinhood_app_trading_volume_b_usd * 1000000000 as crypto_robinhood_app_trading_volume_b_usd
        , mm.crypto_bitstamp_exchange_trading_volume_b_usd * 1000000000 as crypto_bitstamp_exchange_trading_volume_b_usd
        , mm.options_contracts_trading_volume_m * 1000000 as options_contracts_trading_volume_m
    from date_spine ds
    left join manual_trading_volume_monthly mm
        on ds.date = mm.date
)

, forward_fill_volume as (
    select
        date
        -- Forward-fill monthly values across all days in the month
        , max(equity_trading_volume_b_usd) over (
            partition by date_trunc('month', date)
            order by date 
            rows between unbounded preceding and current row
        ) as equity_trading_volume_b_usd
        , max(crypto_robinhood_app_trading_volume_b_usd) over (
            partition by date_trunc('month', date)
            order by date 
            rows between unbounded preceding and current row
        ) as crypto_robinhood_app_trading_volume_b_usd
        , max(crypto_bitstamp_exchange_trading_volume_b_usd) over (
            partition by date_trunc('month', date)
            order by date 
            rows between unbounded preceding and current row
        ) as crypto_bitstamp_exchange_trading_volume_b_usd
        , max(options_contracts_trading_volume_m) over (
            partition by date_trunc('month', date)
            order by date 
            rows between unbounded preceding and current row
        ) as options_contracts_trading_volume_m
    from volume_with_gaps
)

select
    date
    , equity_trading_volume_b_usd as equities_volume
    , crypto_robinhood_app_trading_volume_b_usd
    , crypto_bitstamp_exchange_trading_volume_b_usd
    , crypto_robinhood_app_trading_volume_b_usd + crypto_bitstamp_exchange_trading_volume_b_usd as crypto_volume
    , options_contracts_trading_volume_m as options_volume
from forward_fill_volume
