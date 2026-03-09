{{ config( materialized="table", snowflake_warehouse="STABLECOIN_APY_SMALL") }}

select
    timestamp
    , name
    , apy * 100 as apy
    , borrow_apy * 100 as borrow_apy
    , tvl
    , symbol
    , protocol
    , type
    , chain
    , link
    , tvl_score as risk_score
    , daily_avg_apy_l7d
from {{ ref("fact_stablecoin_apy") }}
union all
select
    timestamp
    , name
    , apy * 100 as apy
    , null as borrow_apy
    , tvl
    , symbol
    , protocol
    , type
    , chain
    , link
    , tvl_score risk_score
    , null as daily_avg_apy_l7d
from {{ ref("fact_fedfunds_rates") }}
qualify row_number() over (partition by name, protocol, link order by timestamp desc) = 1