{{
    config(
        materialized="table",
        snowflake_warehouse="LIDO",
        database="lido",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    fees AS (
        SELECT
            date
            , 'ETH' AS token
            , coalesce(block_rewards_native, 0) as block_rewards_native
            , coalesce(mev_priority_fees_native, 0) as mev_priority_fees_native
            , coalesce(fees_native, 0) as fees_native
        FROM {{ ref('fact_lido_fees_revs_expenses') }}
    )
    , revenues_expenses AS (
        SELECT
            date
            , 'stETH' AS token
            , coalesce(protocol_revenue_native, 0) as protocol_revenue_native
            , coalesce(primary_supply_side_revenue_native, 0) as primary_supply_side_revenue_native
            , coalesce(secondary_supply_side_revenue_native, 0) as secondary_supply_side_revenue_native
            , coalesce(total_supply_side_revenue_native, 0) as total_supply_side_revenue_native
            , coalesce(treasury_fee_allocation_native, 0) as treasury_fee_allocation_native
            , coalesce(validator_fee_allocation_native, 0) as validator_fee_allocation_native
        FROM {{ ref('fact_lido_fees_revs_expenses') }}
    )
    , token_incentives_cte AS (
        SELECT
            date
            , token
            , coalesce(amount_native, 0) AS token_incentives_native
        FROM
            {{ ref('fact_lido_token_incentives') }}
    )
    , eth_deposited AS (
        SELECT
            date
            , 'ETH' AS token
            , coalesce(num_staked_eth, 0) as num_staked_eth
        FROM {{ ref('fact_lido_staked_eth_count_with_USD_and_change') }}
    )
    , steth_outstanding AS (
        SELECT
            date
            , 'stETH' AS token
            , coalesce(num_staked_eth, 0) AS outstanding_supply_native
        FROM {{ ref('fact_lido_staked_eth_count_with_USD_and_change') }}
    )
    , treasury_cte AS (
        SELECT
            date
            , token
            , coalesce(SUM(native_balance), 0) AS treasury_value_native
        FROM
            {{ ref('fact_lido_dao_treasury') }}
        GROUP BY 1, 2
    )
    , treasury_native_cte AS (
        SELECT
            date
            , token
            , coalesce(SUM(native_balance), 0) AS treasury_native
        FROM
            {{ ref('fact_lido_dao_treasury') }}
        WHERE token = 'LDO'
        GROUP BY 1, 2
    )
    , net_treasury_cte AS (
        SELECT
            date
            , token
            , coalesce(SUM(native_balance), 0) AS net_treasury_value_native
        FROM {{ ref('fact_lido_dao_treasury') }}
        WHERE token <> 'LDO'
        GROUP BY 1, 2
    )
    , date_spine AS (
        {{ custom_date_spine(
            ctes_list=[
                'fees',
                'revenues_expenses',
                'treasury_cte',
                'token_incentives_cte',
                'eth_deposited'
            ],
            column_name='token'
        ) }}
    )
SELECT
    date_spine.date
    , 'lido' as artemis_id
    , upper(date_spine.token) as token

    -- Standardized Metrics

    -- Usage Data
    , eth_deposited.num_staked_eth as lst_tvl_native
    , eth_deposited.num_staked_eth as tvl_native

    -- Fee Data
    , fees.mev_priority_fees_native as mev_priority_fees_native
    , fees.block_rewards_native as block_rewards_native
    , fees.fees_native as yield_generated_native
    , fees.fees_native as fees_native
    , revenues_expenses.treasury_fee_allocation_native as treasury_fee_allocation_native
    , revenues_expenses.validator_fee_allocation_native as validator_fee_allocation_native

    -- Financial Statements
    , revenues_expenses.protocol_revenue_native as revenue_native
    , token_incentives_cte.token_incentives_native as token_incentives_native
    , token_incentives_cte.token_incentives_native as total_expenses_native
    , revenues_expenses.protocol_revenue_native - token_incentives_cte.token_incentives_native as earnings_native

    --Treasury Metrics
    , treasury_cte.treasury_value_native as treasury_native
    , net_treasury_cte.net_treasury_value_native as net_treasury_native
    , treasury_native_cte.treasury_native as own_token_treasury_native

FROM date_spine
LEFT JOIN fees
    ON date_spine.date = fees.date
    AND date_spine.token = fees.token
LEFT JOIN revenues_expenses
    ON date_spine.date = revenues_expenses.date
    AND date_spine.token = revenues_expenses.token
LEFT JOIN treasury_cte
    ON date_spine.date = treasury_cte.date
    AND date_spine.token = treasury_cte.token
LEFT JOIN treasury_native_cte
    ON date_spine.date = treasury_native_cte.date
    AND date_spine.token = treasury_native_cte.token
LEFT JOIN net_treasury_cte
    ON date_spine.date = net_treasury_cte.date
    AND date_spine.token = net_treasury_cte.token
LEFT JOIN token_incentives_cte
    ON date_spine.date = token_incentives_cte.date
    AND date_spine.token = token_incentives_cte.token
LEFT JOIN steth_outstanding
    ON date_spine.date = steth_outstanding.date
    AND date_spine.token = steth_outstanding.token
LEFT JOIN eth_deposited
    ON date_spine.date = eth_deposited.date
    AND date_spine.token = eth_deposited.token
WHERE {{ filter_null_metrics(['fees', 'revenues_expenses', 'treasury_cte', 'treasury_native_cte', 'net_treasury_cte', 'token_incentives_cte', 'steth_outstanding', 'eth_deposited']) }}