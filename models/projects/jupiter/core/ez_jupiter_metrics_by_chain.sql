{{
    config(
        materialized="table",
        snowflake_warehouse="JUPITER",
        database="jupiter",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with jupiter_data as (
    select
        date
        , price
        , market_cap
        , fdmc
        , token_volume
        , aggregator_volume
        , perp_volume
        , aggregator_txns
        , perp_txns
        , txns
        , aggregator_dau
        , perp_dau
        , dau
        , lending_deposits
        , lending_loans
        , lst_tvl
        , perp_tvl
        , tvl
        , aggregator_fees
        , perp_fees
        , fees
        , lp_fee_allocation
        , treasury_fee_allocation
        , revenue
        , buybacks
        , token_turnover_circulating
        , token_turnover_fdv
    from {{ref("ez_jupiter_metrics")}}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['jupiter_data']) }}
)

select
    date_spine.date
    , 'solana' as chain
    , 'jupiter' as artemis_id

    -- Market Metrics
    , jupiter_data.price
    , jupiter_data.market_cap
    , jupiter_data.fdmc
    , jupiter_data.token_volume

    -- Usage Metrics
    , jupiter_data.aggregator_volume
    , jupiter_data.perp_volume

    , jupiter_data.aggregator_txns
    , jupiter_data.perp_txns
    , jupiter_data.txns

    , jupiter_data.aggregator_dau
    , jupiter_data.perp_dau
    , jupiter_data.dau

    , jupiter_data.lending_deposits
    , jupiter_data.lending_loans

    -- TVL Metrics
    , jupiter_data.lst_tvl
    , jupiter_data.perp_tvl
    , jupiter_data.tvl

    , jupiter_data.aggregator_fees
    , jupiter_data.perp_fees
    , jupiter_data.fees
    , jupiter_data.lp_fee_allocation
    , jupiter_data.treasury_fee_allocation

    -- Revenue Metrics
    , jupiter_data.revenue
    , jupiter_data.buybacks

    -- Other Metrics
    , jupiter_data.token_turnover_circulating
    , jupiter_data.token_turnover_fdv
from date_spine
left join jupiter_data using (date)