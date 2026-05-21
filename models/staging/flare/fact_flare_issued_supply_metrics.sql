{{ config(materialized="table", snowflake_warehouse='FLARE') }}

{# Flare supply model with era-aware forward projection.

   Historical data (through the seed's last date) comes from the manual seed.
   Forward projection accounts for known schedule changes:
     - FlareDrops ended 2026-01-30 (36-month program completed per FIP.01)
     - Fixed 66M FLR/month burn program ended January 2026
     - Backer vesting completed Q1 2026
     - FIP.16 cut inflation from 5% to 3% (approved 2026-04-24)
     - Post-program, on-chain transaction fee burns continue (sourced from fact_flare_fees_native)

   Sources:
     - https://dev.flare.network/support/flr (canonical allocation)
     - https://flare.network/news/beyond-flaredrops-flr-enters-operational-utility-era
     - https://flare.network/news/flare-to-burn-2-1-billion-flr-tokens-to-support-ecosystem-health
     - FIP.16: inflation 5% -> 3%, approved 2026-04-24 #}

with seed_data as (
    select
        date,
        foundation_unlocks_daily,
        team_unlocks_daily,
        total_unlocks_daily,
        burns_daily
    from {{ source('MANUAL_STATIC_TABLES', 'flare_daily_supply_data_2') }}
)
, seed_last_rates as (
    select
        foundation_unlocks_daily,
        team_unlocks_daily
    from seed_data
    where date = (select max(date) from seed_data)
)
, forward_dates as (
    select date
    from {{ ref('dim_date_spine') }}
    where date > (select max(date) from seed_data)
      and date < to_date(sysdate())
)
, onchain_burns as (
    select date, coalesce(fees_native, 0) as fees_native
    from {{ ref('fact_flare_fees_native') }}
)
, forward_projected as (
    select
        fd.date,
        lr.foundation_unlocks_daily,
        lr.team_unlocks_daily,
        lr.foundation_unlocks_daily + lr.team_unlocks_daily
            + case when fd.date <= '2026-03-31' then 1690154.032258 else 0 end
            as total_unlocks_daily,
        coalesce(ob.fees_native, 0) as burns_daily
    from forward_dates fd
    cross join seed_last_rates lr
    left join onchain_burns ob on fd.date = ob.date
)
, combined_schedule as (
    select * from seed_data
    union all
    select * from forward_projected
)

, raw_base_data as (
    select
        date,
        foundation_unlocks_daily,
        team_unlocks_daily,
        total_unlocks_daily,
        burns_daily,

        sum(foundation_unlocks_daily) over (order by date) as cum_foundation_unlocks_raw,
        sum(team_unlocks_daily) over (order by date) as cum_team_unlocks_raw,
        sum(total_unlocks_daily) over (order by date) as cum_total_unlocks_raw,
        sum(burns_daily) over (order by date) as cum_burns_raw
    from combined_schedule
)

, base_data as (
    select
        date,
        foundation_unlocks_daily,
        team_unlocks_daily,
        total_unlocks_daily,
        burns_daily,

        lag(cum_foundation_unlocks_raw, 1, 0) over (order by date) as cumulative_foundation_unlocks,
        lag(cum_team_unlocks_raw, 1, 0) over (order by date) as cumulative_team_unlocks,
        lag(cum_total_unlocks_raw, 1, 0) over (order by date) as cumulative_unlocks,
        lag(cum_burns_raw, 1, 0) over (order by date) as cumulative_burns
    from raw_base_data
)

, inflation_model (
    date,
    foundation_unlocks_daily,
    cumulative_foundation_unlocks,
    team_unlocks_daily,
    cumulative_team_unlocks,
    total_unlocks_daily,
    cumulative_unlocks,
    burns_daily,
    cumulative_burns,
    daily_inflation,
    cumulative_inflation,
    circulating_supply
) as (

    select
        date,
        foundation_unlocks_daily,
        cumulative_foundation_unlocks,
        team_unlocks_daily,
        cumulative_team_unlocks,
        total_unlocks_daily,
        cumulative_unlocks,
        burns_daily,
        cumulative_burns,
        cast(0.0 as double) as daily_inflation,
        cast(0.0 as double) as cumulative_inflation,
        cumulative_unlocks - cumulative_burns as circulating_supply
    from base_data
    where date = (select min(date) from base_data)

    union all

    select
        b.date,
        b.foundation_unlocks_daily,
        b.cumulative_foundation_unlocks,
        b.team_unlocks_daily,
        b.cumulative_team_unlocks,
        b.total_unlocks_daily,
        b.cumulative_unlocks,
        b.burns_daily,
        b.cumulative_burns,

        case
            when b.date < '2023-01-10' then 0.0
            when b.date < '2023-07-05' then im.circulating_supply * 0.10 / 365
            when b.date < '2024-07-05' then im.circulating_supply * 0.07 / 365
            when b.date < '2026-04-24' then im.circulating_supply * 0.05 / 365
            else im.circulating_supply * 0.03 / 365
        end as daily_inflation,

        im.cumulative_inflation +
            case
                when b.date < '2023-01-10' then 0.0
                when b.date < '2023-07-05' then im.circulating_supply * 0.10 / 365
                when b.date < '2024-07-05' then im.circulating_supply * 0.07 / 365
                when b.date < '2026-04-24' then im.circulating_supply * 0.05 / 365
                else im.circulating_supply * 0.03 / 365
            end as cumulative_inflation,

        b.cumulative_unlocks +
            (
                im.cumulative_inflation +
                case
                    when b.date < '2023-01-10' then 0.0
                    when b.date < '2023-07-05' then im.circulating_supply * 0.10 / 365
                    when b.date < '2024-07-05' then im.circulating_supply * 0.07 / 365
                    when b.date < '2026-04-24' then im.circulating_supply * 0.05 / 365
                    else im.circulating_supply * 0.03 / 365
                end
            ) - b.cumulative_burns as circulating_supply

    from inflation_model im
    join base_data b on b.date = dateadd(day, 1, im.date)
)

select
    date,
    100000000000 as initial_supply,
    daily_inflation,
    burns_daily,
    total_unlocks_daily,
    cumulative_inflation as inflation,
    cumulative_burns as burns,
    initial_supply + cumulative_inflation as max_supply_to_date,
    initial_supply + cumulative_inflation - burns as total_supply_to_date,
    cumulative_foundation_unlocks,
    case
        when 71300000000 - cumulative_foundation_unlocks > 0 then 71300000000 - cumulative_foundation_unlocks
        else 0
    end as foundation_balance,
    total_supply_to_date - burns - foundation_balance as issued_supply,
    cumulative_team_unlocks,
    case
        when 28700000000 - cumulative_team_unlocks > 0 then 28700000000 - cumulative_team_unlocks
        else 0
    end as team_vesting_balance,
    cumulative_unlocks,
    circulating_supply
from inflation_model
order by date
