{{ config(materialized="table", snowflake_warehouse='MEDIUM') }}

with foundation_addresses as (
    select lower('0xFe89cc7aBB2C4183683ab71653C4cdc9B02D44b7') as user_address -- DAO wallet
    union all
    select lower('0x690F0581eCecCf8389c223170778cD9D029606F2') as user_address -- Foundation wallet
),

locked_wallet as (
    select lower('0xd7a029db2585553978190db5e85ec724aa4df23f') as user_address
),

all_tracked_addresses as (
    select user_address from foundation_addresses
    union all
    select user_address from locked_wallet
),

-- Step 2: Calendar table
calendar as (
    select date as day
    from {{ ref("dim_date_spine") }}
    where date between '2021-08-29' and to_date(sysdate())
),

-- Step 3: Build full (day x address) grid to power the forward-fill. One row per day<>user_address pair
address_day_grid as (
    select
        c.day,
        a.user_address
    from calendar c
    cross join all_tracked_addresses a
),

-- Step 4: Pull ENS balances
raw_balances as (
    select
        date_trunc('day', block_timestamp) as day,
        address AS user_address,
        balance_token / 1e18 as balance
    from {{ ref('fact_ethereum_address_balances_by_token') }}
    where contract_address = lower('0xC18360217D8F7Ab5e7c516566761Ea12Ce7F9D72') --ENS token
      and address in (select user_address from all_tracked_addresses)
),

-- Step 5: Join and forward-fill
joined as (
    select
        g.day as calendar_day,
        g.user_address,
        b.day as balance_day,
        b.balance
    from address_day_grid g
    left join raw_balances b
      on g.user_address = b.user_address and g.day >= b.day
),

filled as (
    select
        calendar_day,
        user_address,
        first_value(balance) ignore nulls over (
            partition by user_address, calendar_day
            order by balance_day desc
        ) as filled_balance,
        row_number() over (
            partition by user_address, calendar_day
            order by balance_day desc nulls last
        ) as rn
    from joined
),

latest_balances as (
    select
        calendar_day as day,
        user_address,
        coalesce(filled_balance, 0) as balance
    from filled
    where rn = 1
),

-- Separate foundation vs locked
split_balances as (
    select
        day,
        sum(case when user_address = '0xd7a029db2585553978190db5e85ec724aa4df23f' then balance else 0 end) as locked_supply,
        sum(case when user_address != '0xd7a029db2585553978190db5e85ec724aa4df23f' then balance else 0 end) as foundation_balance
    from latest_balances
    group by day
)

-- Final supply metrics
select
    day as date,
    100000000 as max_supply,
    100000000 as total_supply,
    foundation_balance,
    total_supply - foundation_balance as outstanding_supply,
    locked_supply,
    outstanding_supply - locked_supply as circulating_supply_native
from split_balances
order by date
