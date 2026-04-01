{{
    config(
        materialized="incremental",
        snowflake_warehouse="STRIDE",
        database="stride",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    -- Alternative fundamental source from BigQuery, preferred when possible over Snowflake data
    fundamental_data as (
        select
            * EXCLUDE date,
            TO_TIMESTAMP_NTZ(date) AS date
        from {{ source('PROD_LANDING', 'ez_stride_metrics') }}
    )
    , market_data as ({{ get_coingecko_metrics("stride") }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'market_data'
            ]
        ) }}
    )

select
    date_spine.date
    ,'stride' as artemis_id

    --Standardized Metrics
    --Market Metrics
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    --Chain Usage Metrics
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau
    , fundamental_data.wau as chain_wau
    , fundamental_data.mau as chain_mau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns
    , fundamental_data.returning_users as returning_users
    , fundamental_data.new_users as new_users
    , fundamental_data.tvl as tvl
    , fundamental_data.tvl_net_change as tvl_net_change
    , fundamental_data.tvl as lst_tvl
    , fundamental_data.tvl_net_change as lst_tvl_net_change

    --Cashflow Metrics
    , fundamental_data.total_staking_yield_usd as yield_generated
    , fundamental_data.fees_usd as chain_fees
    , chain_fees + yield_generated as fees
    , (yield_generated * .1) as treasury_fee_allocation
    , (yield_generated * .9) as service_fee_allocation
    , chain_fees as validator_fee_allocation

    -- Financial Statement Metrics
    , treasury_fee_allocation as passive_revenue
    , validator_fee_allocation as active_revenue
    , coalesce(passive_revenue, 0) + coalesce(active_revenue, 0) as revenue

    --Financial Statement Metrics
    , fundamental_data.protocol_earnings_usd AS earnings


    -- Other Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join market_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())