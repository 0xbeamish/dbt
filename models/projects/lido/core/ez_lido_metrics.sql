{{
    config(
        materialized="incremental",
        snowflake_warehouse="LIDO",
        database="lido",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fees_revenue_expenses as (
        SELECT
            date
            , coalesce(block_rewards, 0) as block_rewards
            , coalesce(mev_priority_fees, 0) as mev_priority_fees
            , coalesce(total_staking_yield, 0) as yield_generated
            , coalesce(fees, 0) as fees
            , coalesce(validator_fee_allocation, 0) as validator_fee_allocation
            , coalesce(treasury_fee_allocation, 0) as treasury_fee_allocation
            , coalesce(protocol_revenue, 0) as protocol_revenue
            , coalesce(primary_supply_side_revenue, 0) as primary_supply_side_revenue
            , coalesce(secondary_supply_side_revenue, 0) as secondary_supply_side_revenue
            , coalesce(total_supply_side_revenue, 0) as total_supply_side_revenue
        FROM {{ ref('fact_lido_fees_revs_expenses') }}
    )
    , staked_eth_metrics as (
        select
            date
            , coalesce(num_staked_eth, 0) as num_staked_eth
            , coalesce(amount_staked_usd, 0) as amount_staked_usd
            , coalesce(num_staked_eth_net_change, 0) as num_staked_eth_net_change
            , coalesce(amount_staked_usd_net_change, 0) as amount_staked_usd_net_change
        from {{ ref('fact_lido_staked_eth_count_with_USD_and_change') }}
    )
    , treasury_cte as (
        SELECT
            date
            , coalesce(sum(usd_balance), 0) as treasury_value
        FROM
            {{ ref('fact_lido_dao_treasury') }}
        GROUP BY 1
    )
    , treasury_native_cte as (
        SELECT
            date
            , coalesce(sum(native_balance), 0) as treasury_native
        FROM
            {{ ref('fact_lido_dao_treasury') }}
        WHERE token = 'LDO'
        GROUP BY 1
    )
    , net_treasury_cte as (
        SELECT
            date
            , coalesce(sum(usd_balance), 0) as net_treasury_value
        FROM {{ ref('fact_lido_dao_treasury') }}
        WHERE token <> 'LDO'
        group by 1
    )
    , token_incentives_cte as (
        SELECT
            date
            , coalesce(sum(amount_usd), 0) as token_incentives
        FROM
            {{ ref('fact_lido_token_incentives') }}
        GROUP BY 1
    )
    , market_metrics as (
        {{ get_coingecko_metrics('lido-dao') }}
    )
    , tokenholder_cte as (
        SELECT
            date,
            coalesce(token_holder_count, 0) as token_holder_count
        FROM
            {{ ref('fact_ldo_tokenholder_count')}}
    )
    , supply_data as (
        select * from {{ ref('fact_lido_supply_data') }}
    )
    , net_emissions_holder_revenue as (
        WITH monthly_supply AS (
            SELECT DISTINCT
                DATE_TRUNC(MONTH, date) AS date,
                FIRST_VALUE(float) OVER (PARTITION BY DATE_TRUNC(MONTH, date) ORDER BY date) AS circulating_supply
            FROM supply_data
        )

        , holder_revenue AS (
            SELECT 
                DATE_TRUNC(MONTH, date) AS date
                , SUM(protocol_revenue) AS holder_revenue
            FROM fees_revenue_expenses
            GROUP BY 1
        )

        SELECT 
            monthly_supply.date,
            (circulating_supply - LAG(circulating_supply) OVER (ORDER BY monthly_supply.date)) * market_metrics.price AS net_emissions,
            h.holder_revenue - ((circulating_supply - LAG(circulating_supply) OVER (ORDER BY monthly_supply.date)) * market_metrics.price) AS token_holder_value_accrual,
            net_emissions / h.holder_revenue AS net_emissions_to_holder_revenue
        FROM monthly_supply
        LEFT JOIN holder_revenue h USING (date)
        LEFT JOIN market_metrics USING (date)
    )
    , dau_txns as (
        SELECT
            date
            , sum(dau) as dau
            , sum(txns) as txns
        FROM {{ ref('fact_lido_dau_txns') }}
        group by 1
    )
    , date_spine as (
        SELECT date
        FROM {{ ref('dim_date_spine') }}
        WHERE date BETWEEN DATE '2020-12-19' AND TO_DATE(SYSDATE())
    )
select
    ds.date
    , 'lido' as artemis_id

    -- Standardized Metrics
    
    -- Market Data
    , market_metrics.price
    , market_metrics.fdmc
    , market_metrics.market_cap
    , market_metrics.token_volume

    -- Usage Data
    , staked_eth_metrics.amount_staked_usd as lst_tvl
    , staked_eth_metrics.amount_staked_usd as tvl
    , staked_eth_metrics.num_staked_eth as lst_tvl_native
    , staked_eth_metrics.num_staked_eth as tvl_native
    , staked_eth_metrics.amount_staked_usd_net_change as lst_tvl_net_change
    , staked_eth_metrics.num_staked_eth_net_change as lst_tvl_native_net_change
    , fees_revenue_expenses.yield_generated as yield_generated
    , staked_eth_metrics.amount_staked_usd_net_change as amount_staked_usd_net_change
    , staked_eth_metrics.num_staked_eth_net_change as num_staked_eth_net_change
    , dau_txns.dau as dau -- BAM DAU
    , dau_txns.txns as txns -- BAM TXNS
    
    -- Fee Data
    , fees_revenue_expenses.mev_priority_fees as mev_priority_fees
    , fees_revenue_expenses.block_rewards as block_rewards
    , fees_revenue_expenses.fees as fees
    , fees_revenue_expenses.treasury_fee_allocation as treasury_fee_allocation
    , fees_revenue_expenses.validator_fee_allocation as validator_fee_allocation
    
    -- Financial Statement
    , fees_revenue_expenses.protocol_revenue as passive_revenue
    , fees_revenue_expenses.protocol_revenue as revenue
    , token_incentives_cte.token_incentives as token_incentives
    , token_incentives_cte.token_incentives as total_expenses
    , fees_revenue_expenses.protocol_revenue - token_incentives_cte.token_incentives as earnings
    
    --Treasury Data
    , treasury_cte.treasury_value as treasury
    , net_treasury_cte.net_treasury_value as net_treasury
    , treasury_native_cte.treasury_native as own_token_treasury_native
    , treasury_native_cte.treasury_native * market_metrics.price as own_token_treasury

    --Supply Data
    , supply_data.max_supply as max_supply_native
    , supply_data.total_supply as total_supply_native
    , supply_data.issued_supply as outstanding_supply_native
    , supply_data.float as circulating_supply_native

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_fdv as token_turnover_fdv
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    
    -- Bespoke Metrics
    , tokenholder_cte.token_holder_count as token_holder_count
    , net_emissions_holder_revenue.token_holder_value_accrual
    , net_emissions_holder_revenue.net_emissions_to_holder_revenue
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine ds
left join staked_eth_metrics using(date)
left join fees_revenue_expenses using(date)
left join treasury_cte using(date)
left join treasury_native_cte using(date)
left join net_treasury_cte using(date)
left join token_incentives_cte using(date)
left join market_metrics using(date)
left join tokenholder_cte using(date)
left join supply_data using(date)
left join net_emissions_holder_revenue using(date)
left join dau_txns using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())