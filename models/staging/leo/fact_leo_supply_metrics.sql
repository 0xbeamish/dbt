{{config(materialized = 'table', snowflake_warehouse='LEO')}}

with date_spine as (
    SELECT * 
    FROM {{ ref("dim_date_spine") }}
    WHERE date < to_date(sysdate()) AND date >= (SELECT MIN(date) FROM {{ ref("fact_leo_revenue") }})
)
, leo_revenue as (
    SELECT 
        date, 
        SUM(leo_burn_amount) AS revenue_native
    FROM {{ ref("fact_leo_revenue") }}
    GROUP BY 1
)
, daily_burns_with_cumulative as (
    SELECT 
        ds.date,
        COALESCE(lr.revenue_native, 0) AS revenue_native,
        SUM(COALESCE(lr.revenue_native, 0)) OVER (ORDER BY ds.date ROWS UNBOUNDED PRECEDING) AS cumulative_burns
    FROM date_spine ds
    LEFT JOIN leo_revenue lr ON ds.date = lr.date
)
select 
    date,
    1000000000 as max_supply_native,
    revenue_native as daily_burns_native,
    cumulative_burns as cumulative_burns_native,
    -- There is a 2,469,394.1 discrepancy between the 1B - Burns calculation, but this can be attributed to burns events that happened on the exchange directly through
    -- recovered funds from Crypto Capital and the Bitfinex Hack. (https://www.bitfinex.com/wp-2019-05.pdf)
    1000000000 - cumulative_burns - 2469394.1 as total_supply_native, --one time burn event that is not present in cumulative burns
    1000000000 - cumulative_burns - 2469394.1 as outstanding_supply_native, --one time burn event that is not present in cumulative burns
    1000000000 - cumulative_burns - 2469394.1 as circulating_supply_native, --one time burn event that is not present in cumulative burns
from daily_burns_with_cumulative
