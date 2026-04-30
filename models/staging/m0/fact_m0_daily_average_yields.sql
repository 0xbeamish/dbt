{{config(materialized='table', snowflake_warehouse='M0')}}

select date, yield_to_maturity * 100 as yield_to_maturity, remaining_term
from {{source('dlt_landing', '_dlt_loads')}} loads 
inner join {{source('dlt_landing', 'm0_collateral')}} collateral on loads.load_id = _dlt_load_id
inner join {{source('dlt_landing', 'm0_collateral__collateral_daily_averages')}} averages on collateral._dlt_id = averages._dlt_parent_id
qualify row_number() over(partition by date order by inserted_at desc) = 1