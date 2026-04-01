{{
    config(
        materialized="table",
        snowflake_warehouse="SYNTHETIX",
        database="synthetix",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    treasury_by_token as (
        SELECT
            date
            , token
        , sum(usd_balance) as treasury
        , sum(native_balance) as treasury_native
    FROM {{ ref('fact_synthetix_treasury_by_token') }}
    where usd_balance > 0
    group by 1,2
    )
    , net_treasury as (
        SELECT
            date
            , token
            , sum(usd_balance) as net_treasury
            , sum(native_balance) as net_treasury_native
        FROM {{ ref('fact_synthetix_treasury_by_token') }}
        where token <> 'SNX'
        and usd_balance > 0
        group by 1,2
    )
    , treasury_native as (
        SELECT
            date
            , token
            , sum(usd_balance) as own_token_treasury
            , sum(native_balance) as own_token_treasury_native
        FROM {{ ref('fact_synthetix_treasury_by_token') }}
        where token = 'SNX'
        and native_balance > 0
        group by 1,2
    ) 
    , tvl as (
        select
            date
            , case
                when symbol IS NULL AND lower(contract_address) = lower('0xb2f30a7c980f052f02563fb518dcc39e6bf38175') then 'snxUSD'
                when symbol IS NULL AND lower(contract_address) = lower('0x8700daec35af8ff88c16bdf0418774cb3d7599b4') then 'sUSD'
                else symbol
            end as token
            , sum(balance_raw) as tvl_raw
            , sum(balance_native) as tvl_native
            , sum(balance) as tvl
        from {{ ref('fact_synthetix_tvl_by_token_and_chain') }}
        group by 1,2
    )
    , date_token_spine as (
        SELECT
            distinct
            date
            , token
        from {{ ref('dim_date_spine') }}
        CROSS JOIN (
                    SELECT distinct token from treasury_by_token
                    UNION
                    SELECT distinct token from net_treasury
                    UNION
                    SELECT distinct token from treasury_native
                    UNION
                    SELECT distinct token from tvl
                    )
        where date between '2019-08-11' and to_date(sysdate()) AND token is not null
    ), 
    token_cashflow as (
        select
            date
            , token
            , sum(fee_allocation) as token_fee_allocation
        from {{ ref("fact_synthetix_token_cashflow_by_token_and_chain") }}
        group by 1,2
    )
    , service_cashflow as (
        select
            date
            , token
            , sum(service_cashflow) as service_cashflow
        from {{ ref("fact_synthetix_service_cashflow_by_token_and_chain") }}
        group by 1,2
    )   
    , treasury_cashflow as (
        select
            date
            , symbol as token
            , sum(treasury_cashflow) as treasury_cashflow
        from {{ ref("fact_synthetix_treasury_cashflow_by_token_and_chain") }}
        group by 1,2
    )
    , fee_sharing_cashflow as (
        select
            date
            , token
            , sum(fee_sharing_fee_allocation) as fee_sharing_fee_allocation
        from {{ ref("fact_synthetix_fee_sharing_cashflow_by_token_and_chain") }}
        group by 1,2
    )
    , fees as (
        select
            date
            , token
            , sum(fees_usd) as fees_usd
            , sum(fees_native) as fees_native
        from {{ ref("fact_synthetix_fees_by_token_and_chain") }}
        group by 1,2
    )
select
    date_token_spine.date
    , date_token_spine.token

    -- Standardized Metrics

    -- Crypto Metrics
    , coalesce(tvl.tvl, 0) as tvl
    , coalesce(tvl.tvl - lag(tvl.tvl) over (order by date_token_spine.date), 0) as tvl_net_change
    , coalesce(tvl.tvl_native, 0) as tvl_native
    , coalesce(tvl.tvl_native - lag(tvl.tvl_native) over (order by date_token_spine.date), 0) as tvl_native_net_change

    -- Cashflow Metrics
    , coalesce(fees.fees_usd, 0) as fees
    , coalesce(fees.fees_native, 0) as fees_native
    , coalesce(token_cashflow.token_fee_allocation, 0) as token_fee_allocation
    , coalesce(service_cashflow.service_cashflow, 0) as lp_fee_allocation
    , coalesce(treasury_cashflow.treasury_cashflow, 0) as treasury_fee_allocation
    , coalesce(fee_sharing_cashflow.fee_sharing_fee_allocation, 0) as staking_fee_allocation

    -- Protocol Metrics
    , coalesce(treasury_by_token.treasury, 0) as treasury
    , coalesce(treasury_by_token.treasury_native, 0) as treasury_native
    , coalesce(net_treasury.net_treasury, 0) as net_treasury
    , coalesce(net_treasury.net_treasury_native, 0) as net_treasury_native
    , coalesce(treasury_native.own_token_treasury, 0) as own_token_treasury
    , coalesce(treasury_native.own_token_treasury_native, 0) as own_token_treasury_native
from date_token_spine
left join treasury_by_token
    on date_token_spine.date = treasury_by_token.date
    and date_token_spine.token = treasury_by_token.token
left join net_treasury
    on date_token_spine.date = net_treasury.date
    and date_token_spine.token = net_treasury.token
left join treasury_native
    on date_token_spine.date = treasury_native.date
    and date_token_spine.token = treasury_native.token
left join tvl
    on date_token_spine.date = tvl.date
    and date_token_spine.token = tvl.token
left join fees
    on date_token_spine.date = fees.date
    and date_token_spine.token = fees.token
left join token_cashflow
    on date_token_spine.date = token_cashflow.date
    and date_token_spine.token = token_cashflow.token
left join service_cashflow
    on date_token_spine.date = service_cashflow.date
    and date_token_spine.token = service_cashflow.token
left join treasury_cashflow
    on date_token_spine.date = treasury_cashflow.date
    and date_token_spine.token = treasury_cashflow.token
left join fee_sharing_cashflow
    on date_token_spine.date = fee_sharing_cashflow.date
    and date_token_spine.token = fee_sharing_cashflow.token
where {{ filter_null_metrics(['treasury_by_token', 'net_treasury', 'treasury_native', 'tvl', 'fees', 'token_cashflow', 'service_cashflow', 'treasury_cashflow', 'fee_sharing_cashflow']) }}
