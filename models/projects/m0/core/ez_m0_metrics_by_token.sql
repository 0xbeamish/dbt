{{
    config(
        materialized="table",
        snowflake_warehouse="M0",
        database="m0",
        schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_token"
    )
}}

with m0_collateral as (
    select 
        date
        , name as token
        , absolute_amount as tvl
        , yield_to_maturity as yield
    from {{ ref("fact_m0_onchain_collateral")}}
    union all
    select 
        date
        , replace(name, '-', ' to ') as token
        , absolute_amount as tvl
        , average_yield_to_maturity as yield
    from {{ ref("fact_m0_treasury_collateral")}}
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['m0_collateral'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , m0_collateral.tvl
    , m0_collateral.yield
from date_spine
left join m0_collateral
    on date_spine.date = m0_collateral.date
    and date_spine.token = m0_collateral.token
where {{ filter_null_metrics(['m0_collateral']) }}