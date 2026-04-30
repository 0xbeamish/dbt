{{config(materialized='table', snowflake_warehouse='M0')}}

select 
    date
    , non_eligible_cash_total/1e6 as non_eligible_cash_total
    , eligible_cash_total/1e6 as eligible_cash_total
    , cash_total/1e6 as cash_total
    , non_eligible_treasury_total/1e6 as non_eligible_treasury_total
    , eligible_treasury_total/1e6 as eligible_treasury_total
    , treasury_total/1e6 as treasury_total
    , non_eligible_total/1e6 as non_eligible_total
    , eligible_total/1e6 as eligible_total
    , total/1e6 as total
from {{source('dlt_landing', '_dlt_loads')}} loads 
inner join {{source('dlt_landing', 'm0_supply')}} supply on loads.load_id = _dlt_load_id
inner join {{source('dlt_landing', 'm0_supply__collateral_time_series_group_by_type')}} time_series on supply._dlt_id = time_series._dlt_parent_id
qualify row_number() over(partition by date order by inserted_at desc) = 1