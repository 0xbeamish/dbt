{{
    config(
        materialized="table",
        snowflake_warehouse="STRIDE",
        database="stride",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    -- Alternative fundamental source from BigQuery, preferred when possible over Snowflake data
    fundamental_data as (select * EXCLUDE date, TO_TIMESTAMP_NTZ(date) AS date from {{ source('PROD_LANDING', 'ez_stride_metrics') }})
    , date_spine as (
        {{ custom_date_spine(ctes_list=['fundamental_data'], column_name='chain') }}
    )

select
    date_spine.date
    , 'stride' as aretmis_id
    , date_spine.chain

    --Standardized Metrics

    --Chain Usage Metrics
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau
    , fundamental_data.wau as chain_wau
    , fundamental_data.mau as chain_mau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns

    , fundamental_data.avg_txn_fee as chain_avg_txn_fee
    , fundamental_data.tvl as lst_tvl
    , fundamental_data.tvl_net_change as lst_tvl_net_change
    , fundamental_data.tvl
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , fundamental_data.low_sleep_users
    , fundamental_data.high_sleep_users
    , fundamental_data.sybil_users
    , fundamental_data.non_sybil_users


    --Cashflow Metrics
    , fundamental_data.fees_usd as chain_fees
    , fundamental_data.total_staking_yield_usd as yield_generated
    , chain_fees + fundamental_data.protocol_revenue_usd AS fees
    , (yield_generated * .1) as treasury_fee_allocation
    , (yield_generated * .9) as service_fee_allocation
    , chain_fees as validator_fee_allocation

    -- Financial Statements
    , fundamental_data.protocol_earnings_usd AS revenue

from date_spine
left join fundamental_data using (date, chain)