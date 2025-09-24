{% macro aave_deposits_borrows_lender_revenue(chain, protocol, raw_table, int_table) %}

WITH reserve_factor_and_daily_rate_forward_filled AS (
    SELECT 
        date
        , reserve
        , coalesce(
            reserve_factor
            , lag(reserve_factor) ignore nulls OVER (partition by reserve ORDER BY date)
        ) as ff_reserve_factor
        , coalesce(
            old_reserve_factor
            , lag(old_reserve_factor) ignore nulls OVER (partition by reserve ORDER BY date)
        ) as ff_old_reserve_factor
        , stable_borrow_rate/365 as stable_borrow_rate
        , (borrow_index /
            case 
                when dateadd(day, -1, date) = lag(date) over (partition by reserve order by date)
                then LAG(borrow_index) OVER (partition by reserve ORDER BY date)
                else borrow_index
            end
        ) - 1 as daily_borrow_rate
        , ( liquidity_index / 
            case 
                when dateadd(day, -1, date) = lag(date) over (partition by reserve order by date)
                then LAG(liquidity_index) OVER (partition by reserve ORDER BY date)
                else liquidity_index
            end
        ) - 1 as daily_liquidity_rate
        , coalesce(
            ff_reserve_factor
            , ff_old_reserve_factor
            , 0
        ) as reserve_factor
    FROM {{ ref(int_table) }}
)

, data as (
    select 
        raw_data.date
        , underlying_token_price
        , underlying_token
        , supply
        , supply_usd
        , coalesce(supply * daily_liquidity_rate, 0) as deposit_revenue_nominal
        , coalesce(deposit_revenue_nominal * underlying_token_price, 0) as deposit_revenue
        , borrows
        , borrows_usd
        , coalesce(variable_borrows * daily_borrow_rate, 0) as variable_borrow_fees_nominal
        , coalesce(stable_borrows * stable_borrow_rate, 0) as stable_borrow_fees_nominal
        , coalesce(variable_borrow_fees_nominal * underlying_token_price, 0) as variable_borrow_fees
        , coalesce(stable_borrow_fees_nominal * underlying_token_price, 0) as stable_borrow_fees
        , coalesce(variable_borrow_fees_nominal, 0) + coalesce(stable_borrow_fees_nominal, 0) as borrow_fees_nominal
        , coalesce(variable_borrow_fees, 0) + coalesce(stable_borrow_fees, 0) as borrow_fees
        , borrow_fees_nominal * coalesce(reserve_factor, 0) as reserve_factor_revenue_nominal
        , borrow_fees * coalesce(reserve_factor, 0) as reserve_factor_revenue
        , daily_liquidity_rate
        , daily_borrow_rate
        , stable_borrow_rate
        , pow(1 + daily_liquidity_rate, 365) - 1 as liquidity_apy
        , pow(1 + daily_borrow_rate, 365) - 1 as variable_borrow_apy
        , pow(1 + stable_borrow_rate, 365) - 1 as stable_borrow_apy
    from {{ ref(raw_table) }} as raw_data
    left join reserve_factor_and_daily_rate_forward_filled  r
        on raw_data.date = r.date
        and lower(raw_data.underlying_token) = lower(r.reserve)
)

select 
    data.date
    , data.underlying_token as token_address
    , '{{ chain }}' as chain
    , '{{ protocol }}' as app
    , avg(underlying_token_price) as underlying_token_price
    , sum(borrows) as borrows
    , sum(borrows_usd) as borrows_usd
    , sum(supply) as supply
    , sum(supply_usd) as supply_usd
    , sum(deposit_revenue) as deposit_revenue
    , sum(deposit_revenue_nominal) as deposit_revenue_nominal
    , sum(variable_borrow_fees) as variable_borrow_fees
    , sum(variable_borrow_fees_nominal) as variable_borrow_fees_nominal
    , sum(stable_borrow_fees) as stable_borrow_fees
    , sum(stable_borrow_fees_nominal) as stable_borrow_fees_nominal
    , sum(borrow_fees_nominal) as interest_rate_fees_nominal
    , sum(borrow_fees) as interest_rate_fees
    , sum(reserve_factor_revenue_nominal) as reserve_factor_revenue_nominal
    , sum(reserve_factor_revenue) as reserve_factor_revenue
    , avg(daily_liquidity_rate) as daily_liquidity_rate
    , avg(daily_borrow_rate) as daily_borrow_rate
    , avg(stable_borrow_rate) as stable_borrow_rate
    , avg(liquidity_apy) as liquidity_apy
    , avg(variable_borrow_apy) as variable_borrow_apy
    , avg(stable_borrow_apy) as stable_borrow_apy
from data
group by 1, 2

{% endmacro %}