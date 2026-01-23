{{
    config(
        materialized="table",
        snowflake_warehouse="SPARK",
        database="spark",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

with
    spark_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_spark_ethereum_deposits_borrows_lender_revenue"),
                    ref("fact_spark_gnosis_deposits_borrows_lender_revenue"),
                ],
            )
        }}
    )
    , spark_metrics as (
        select
            date
            , chain
            , sum(borrows_usd) as daily_borrows_usd
            , sum(supply_usd) as daily_supply_usd
            , sum(interest_rate_fees) as lending_interest_fees
            , sum(reserve_factor_revenue) as reserve_factor_revenue
        from spark_by_chain
        group by 1, 2
    )
    , spark_liquidation_data as (
        select
            date
            , chain
            , SUM(protocol_fee_usd) AS liquidation_fee
            , SUM(liquidation_bonus_usd) AS liquidation_bonus
            , SUM(liquidated_collateral_amount_usd) AS liquidations
        from {{ ref('fact_spark_ethereum_liquidation_revenue') }}
        group by 1, 2
    )
    , spark_sll_revenue_fees as (
        select
            date,
            'ethereum' as chain,
            revenue,
            fees
        from {{ ref('fact_spark_sll_dune_metrics') }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'spark_metrics',
                'spark_liquidation_data',
                'spark_sll_revenue_fees'
            ],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'spark' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , spark_metrics.daily_borrows_usd as lending_loans
    , spark_metrics.daily_supply_usd as lending_deposits
    , spark_liquidation_data.liquidations as lending_liquidations
    , spark_liquidation_data.liquidation_bonus as lending_liquidation_bonus
    , spark_liquidation_data.liquidation_fee as liquidation_fees

    -- Fee Data
    , spark_metrics.lending_interest_fees as lending_interest_fees
    , spark_sll_revenue_fees.fees as sll_fees
    , coalesce(spark_metrics.lending_interest_fees, 0) + coalesce(spark_sll_revenue_fees.fees, 0) + coalesce(spark_liquidation_data.liquidation_bonus, 0) as fees

    -- Revenue Data
    , spark_metrics.reserve_factor_revenue as lending_interest_revenue
    , spark_sll_revenue_fees.revenue as sll_revenue
    , coalesce(spark_metrics.reserve_factor_revenue, 0) + coalesce(spark_sll_revenue_fees.revenue, 0) + coalesce(spark_liquidation_data.liquidation_fee, 0) as revenue

from date_spine
left join spark_metrics using (date, chain)
left join spark_liquidation_data using (date, chain)
left join spark_sll_revenue_fees using (date, chain)