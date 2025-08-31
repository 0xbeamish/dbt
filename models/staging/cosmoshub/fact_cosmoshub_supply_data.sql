{{ config(materialized="table", snowflake_warehouse="COSMOSHUB") }}

with supply_data as (
    select
        date(date) as date
        , strategic_and_early_adopters
        , all_in_bits_inc
        , public_fund_raisers
        , seed_contributors
        , interchain_foundation
        , block_rewards
        , circulating_supply
    from {{ source('MANUAL_STATIC_TABLES', 'daily_cosmos_supply_data') }}
)
, date_spine as (
    select
        date
    from {{ ref('dim_date_spine') }}
    where date between (select min(date) from supply_data) and (select max(date) from supply_data)
)
, forward_filled_supply_data as (
    select
        date
        , last_value(strategic_and_early_adopters ignore nulls) over (order by date rows between unbounded preceding and current row) as strategic_and_early_adopters
        , last_value(all_in_bits_inc ignore nulls) over (order by date rows between unbounded preceding and current row) as all_in_bits_inc
        , last_value(public_fund_raisers ignore nulls) over (order by date rows between unbounded preceding and current row) as public_fund_raisers
        , last_value(seed_contributors ignore nulls) over (order by date rows between unbounded preceding and current row) as seed_contributors
        , last_value(interchain_foundation ignore nulls) over (order by date rows between unbounded preceding and current row) as interchain_foundation
        , last_value(block_rewards ignore nulls) over (order by date rows between unbounded preceding and current row) as block_rewards
        , last_value(circulating_supply ignore nulls) over (order by date rows between unbounded preceding and current row) as circulating_supply
    from date_spine
    left join supply_data using (date)
)
, final_supply_data as (
    select
        date
        , circulating_supply as circulating_supply_native
        , interchain_foundation as total_protocol_holdings
        , circulating_supply_native + total_protocol_holdings as outstanding_supply_native
        , outstanding_supply_native as total_supply_native
        , total_supply_native as max_supply_native
    from forward_filled_supply_data
)
select
    date
    , max_supply_native
    , total_supply_native
    , total_protocol_holdings
    , outstanding_supply_native
    , circulating_supply_native
from final_supply_data
order by date desc