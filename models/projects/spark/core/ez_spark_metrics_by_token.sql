{{
    config(
        materialized="table",
        snowflake_warehouse="SPARK",
        database="spark",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with
    spark_lending_metrics as (
        select
            date
            , coalesce(cg.symbol, pt.symbol) as symbol
            , sum(borrows) as outstanding_supply_nominal
            , sum(borrows_usd) as outstanding_supply
            , sum(supply) as net_deposits_nominal
            , sum(supply_usd) as net_deposits
            -- Borrow-only / mint-style assets: floor TVL to 0 so they don't drag the agg.
            , case
                when coalesce(sum(supply), 0) <= 0 and coalesce(sum(borrows), 0) > 0 then 0
                else coalesce(net_deposits_nominal, 0) - coalesce(outstanding_supply_nominal, 0)
            end as tvl_nominal
            , case
                when coalesce(sum(supply_usd), 0) <= 0 and coalesce(sum(borrows_usd), 0) > 0 then 0
                else coalesce(net_deposits, 0) - coalesce(outstanding_supply, 0)
            end as tvl
            , sum(deposit_revenue) as supply_side_deposit_revenue
            , sum(deposit_revenue_nominal) as supply_side_deposit_revenue_nominal
            , sum(interest_rate_fees) as interest_rate_fees
            , sum(interest_rate_fees_nominal) as interest_rate_fees_nominal
            , sum(reserve_factor_revenue) as reserve_factor_revenue
            , sum(reserve_factor_revenue_nominal) as reserve_factor_revenue_nominal
            , avg(liquidity_apy) as lend_apy
            , avg(variable_borrow_apy) as borrow_apy
        from {{ ref("fact_spark_ethereum_deposits_borrows_lender_revenue") }} as lender_revenue
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(lender_revenue.token_address)
            and lower(cg.chain) = lower(lender_revenue.chain)
        left join {{ ref("dim_pendle_pt_metadata") }} pt
            on lower(pt.pt_address) = lower(lender_revenue.token_address)
            and lower(pt.chain) = lower(lender_revenue.chain)
        group by 1, 2
    )
    , spark_flashloan_fees as (
        select
            date
            , cg.symbol
            , sum(amount_usd) as flashloan_fees
            , sum(amount_nominal) as flashloan_fees_native
        from {{ ref("fact_spark_ethereum_flashloan_fees") }} as flashloan_fees
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(flashloan_fees.token_address)
            and lower(cg.chain) = lower(flashloan_fees.chain)
        group by 1, 2
    )
    , spark_liquidation_data as (
        select
            date
            , cg.symbol
            , sum(liq.protocol_fee_usd) as liquidation_fee
            , sum(liq.protocol_fee_nominal) as liquidation_fee_native
            , sum(liq.liquidation_bonus_usd) as liquidation_bonus
            , sum(liq.liquidation_bonus_nominal) as liquidation_bonus_native
        from {{ ref("fact_spark_ethereum_liquidation_revenue") }} liq
        left join {{ ref("dim_coingecko_token_map") }} cg
            on lower(cg.contract_address) = lower(liq.debt_asset)
            and lower(cg.chain) = lower(liq.chain)
        group by 1, 2
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'spark_lending_metrics',
                'spark_flashloan_fees',
                'spark_liquidation_data'
            ],
            column_name='symbol'
        ) }}
    )

select
    date_spine.date
    , upper(coalesce(date_spine.symbol, 'OTHER')) as token

    -- Lending
    , outstanding_supply as lending_loans
    , outstanding_supply_nominal as lending_loans_native
    , net_deposits as lending_deposits
    , net_deposits_nominal as lending_deposits_native
    , tvl
    , tvl_nominal as tvl_native

    -- Standardized fee components
    , coalesce(interest_rate_fees, 0) as interest_rate_fees
    , coalesce(interest_rate_fees_nominal, 0) as interest_rate_fees_native
    , coalesce(flashloan_fees, 0) as flashloan_fees
    , coalesce(flashloan_fees_native, 0) as flashloan_fees_native
    , coalesce(spark_liquidation_data.liquidation_fee, 0) as liquidation_fees
    , coalesce(spark_liquidation_data.liquidation_fee_native, 0) as liquidation_fees_native
    , coalesce(spark_liquidation_data.liquidation_bonus, 0) as lending_liquidation_bonus
    , coalesce(spark_liquidation_data.liquidation_bonus_native, 0) as lending_liquidation_bonus_native

    -- Total fees (interest + flashloan + liquidation bonus paid by liquidated user)
    , coalesce(interest_rate_fees, 0)
        + coalesce(flashloan_fees, 0)
        + coalesce(spark_liquidation_data.liquidation_bonus, 0) as fees
    , coalesce(interest_rate_fees_nominal, 0)
        + coalesce(flashloan_fees_native, 0)
        + coalesce(spark_liquidation_data.liquidation_bonus_native, 0) as fees_native

    -- Revenue (reserve factor + flashloan + liquidation protocol fee)
    , coalesce(reserve_factor_revenue, 0)
        + coalesce(flashloan_fees, 0)
        + coalesce(spark_liquidation_data.liquidation_fee, 0) as revenue
    , coalesce(reserve_factor_revenue_nominal, 0)
        + coalesce(flashloan_fees_native, 0)
        + coalesce(spark_liquidation_data.liquidation_fee_native, 0) as revenue_native

    -- APY
    , lend_apy
    , borrow_apy
from date_spine
left join spark_lending_metrics
    on date_spine.date = spark_lending_metrics.date
    and date_spine.symbol = spark_lending_metrics.symbol
left join spark_flashloan_fees
    on date_spine.date = spark_flashloan_fees.date
    and date_spine.symbol = spark_flashloan_fees.symbol
left join spark_liquidation_data
    on date_spine.date = spark_liquidation_data.date
    and date_spine.symbol = spark_liquidation_data.symbol
where {{ filter_null_metrics(['spark_lending_metrics', 'spark_flashloan_fees', 'spark_liquidation_data']) }}
