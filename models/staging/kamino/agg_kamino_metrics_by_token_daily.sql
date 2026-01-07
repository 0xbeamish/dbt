{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
    )
}}

SELECT
    timestamp::date as date 
    , market
    , reserve
    , symbol
    , avg(borrow_tvl) as borrow_tvl
    , avg(deposit_tvl) as deposit_tvl
    , avg(deposit_tvl) - avg(borrow_tvl) as tvl
    , avg(loan_to_value) as loan_to_value
    , avg(borrow_interest_apy) as borrow_interest_apy
    , avg(supply_interest_apy) as supply_interest_apy
    , avg(total_supply) as total_supply
    , avg(total_borrows) as total_borrows
    , avg(total_liquidity) as total_liquidity
    , avg(protocol_take_rate) as protocol_take_rate
    , avg(utilization_ratio) as utilization_ratio
    , max(accumulated_protocol_fees) as accumulated_protocol_fees
    , max(accumulated_protocol_fees) - lag(max(accumulated_protocol_fees)) over (partition by market, reserve order by date) as daily_protocol_fees
    , (avg(total_borrows) * avg(borrow_interest_apy)) / 365 as interest_fees_accrued
FROM {{ ref('fact_kamino_lending_data_hourly') }}
WHERE TRUE
    AND not (
        market = 'ByYiZxp8QrdN9qbdtaAiePN8AAr3qvTPppNJDpf5DVJ5' -- Filter out BONK market on 2 dates where interest fees accrued were abnormally high
        AND timestamp::date between '2024-04-10' and '2024-04-11'
    )
GROUP BY 1, 2, 3, 4