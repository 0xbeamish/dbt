{{config(materialized='table', snowflake_warehouse='M0')}}

select 
    date
    , name
    , absolute_amount/1e6 as absolute_amount
    , relative_amount
    , nav
    , yield_to_maturity * 100 as yield_to_maturity
    , token_balance
from {{source('dlt_landing', '_dlt_loads')}} loads 
inner join {{source('dlt_landing', 'm0_collateral')}} collateral on loads.load_id = _dlt_load_id
inner join {{source('dlt_landing', 'm0_collateral__on_chain_collateral_time_series__groups')}} groups on collateral._dlt_id = groups._dlt_parent_id
inner join {{source('dlt_landing', 'm0_collateral__on_chain_collateral_time_series__groups__datapoints')}} datapoints on datapoints._dlt_parent_id = groups._dlt_id
qualify row_number() over(partition by date, name order by inserted_at desc) = 1