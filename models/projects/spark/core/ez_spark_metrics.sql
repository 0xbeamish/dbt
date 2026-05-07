{{
    config(
        materialized="incremental",
        snowflake_warehouse="SPARK",
        database="spark",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    spark_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_spark_ethereum_deposits_borrows_lender_revenue"),
                ],
            )
        }}
    )
    , spark_metrics as (
        select
            date
            , sum(borrows_usd) as daily_borrows_usd
            , sum(supply_usd) as daily_supply_usd
            , coalesce(sum(supply_usd), 0) - coalesce(sum(borrows_usd), 0) as daily_tvl_usd
            , sum(interest_rate_fees) as lending_interest_fees
            , sum(reserve_factor_revenue) as reserve_factor_revenue
        from spark_by_chain
        group by 1
    )
    , token_incentives as (
        select
            date
            , sum(token_incentives) as token_incentives
        from {{ ref("fact_spark_token_incentives") }}
        group by 1
    )
    , spark_sll_revenue_fees as (
        select
            date,
            revenue,
            fees
        from {{ ref('fact_spark_sll_dune_metrics') }}
    )
    , spark_liquidation_data as (
        select
            date
            , SUM(protocol_fee_usd) AS liquidation_fee
            , SUM(liquidation_bonus_usd) AS liquidation_bonus
            , SUM(liquidated_collateral_amount_usd) AS liquidations
        from {{ ref('fact_spark_ethereum_liquidation_revenue') }}
        group by 1
    )
    , spark_treasury as (
        select
            date
            , treasury
        from {{ ref('fact_spark_treasury') }}
    )
    , market_metrics as ( {{ get_coingecko_metrics("spark-2") }} )
    , date_spine as (
        {{ custom_date_spine(ctes_list=["spark_metrics", "token_incentives", "market_metrics", "spark_sll_revenue_fees", "spark_treasury"]) }}
    )

select
    date_spine.date
    , 'spark' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , spark_metrics.daily_borrows_usd as lending_loans
    , spark_metrics.daily_supply_usd as lending_deposits
    , spark_metrics.daily_tvl_usd as tvl
    , spark_liquidation_data.liquidations as lending_liquidations
    , spark_liquidation_data.liquidation_bonus as lending_liquidation_bonus
    , spark_liquidation_data.liquidation_fee as liquidation_fees

    -- Fee Data
   , spark_metrics.lending_interest_fees
   , spark_sll_revenue_fees.fees as sll_fees
   , coalesce(spark_metrics.lending_interest_fees, 0) + coalesce(spark_sll_revenue_fees.fees, 0) + coalesce(spark_liquidation_data.liquidation_bonus, 0) as fees

    -- Revenue Data
   , spark_sll_revenue_fees.revenue as sll_revenue
   , spark_metrics.reserve_factor_revenue as lending_interest_revenue
   , coalesce(spark_sll_revenue_fees.revenue, 0) + coalesce(spark_metrics.reserve_factor_revenue, 0) + coalesce(spark_liquidation_data.liquidation_fee, 0) as revenue
    , token_incentives.token_incentives
    , token_incentives.token_incentives as expenses
    , coalesce(revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Treasury
    , spark_treasury.treasury

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join spark_metrics using (date)
left join token_incentives using (date)
left join spark_sll_revenue_fees using (date)
left join spark_liquidation_data using (date)
left join spark_treasury using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())