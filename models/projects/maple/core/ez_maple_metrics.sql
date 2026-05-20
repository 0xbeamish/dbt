
{{ 
    config(
        materialized='incremental',
        snowflake_warehouse='MAPLE',
        database='MAPLE',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key=["date", "artemis_id"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref('dim_date_spine') }}
        WHERE date >= '2021-04-29' AND date < TO_DATE(SYSDATE())
    )
    , fees AS (
        SELECT
            date,
            SUM(COALESCE(interest_fee, 0)) AS interest_fees,
            SUM(COALESCE(platform_service_fee, 0)) AS platform_service_fees,
            SUM(COALESCE(delegate_service_fee, 0)) AS delegate_service_fees,
            SUM(COALESCE(platform_management_fee, 0)) AS platform_management_fees,
            SUM(COALESCE(delegate_management_fee, 0)) AS delegate_management_fees
        FROM {{ ref('fact_maple_fees') }}
        GROUP BY 1
    )
    , revenues AS (
        SELECT
            date,
            SUM(revenue) AS revenue
        FROM {{ ref('fact_maple_revenue') }}
        GROUP BY 1
    )
    , token_incentives AS (
        SELECT
            date
            , sum(incentive_native) as token_incentives_native
            , sum(incentive_usd) as token_incentives
        FROM {{ ref('fact_maple_token_incentives') }}
        GROUP BY 1
    )
    , tvl AS (
        SELECT
            date,
            SUM(tvl) AS tvl,
            SUM(outstanding_supply) AS outstanding_supply
        FROM {{ ref('fact_maple_agg_tvl') }}
        GROUP BY 1
    )
    , treasury AS (
        SELECT
            date,
            SUM(balance) AS treasury, 
            SUM(
                CASE WHEN LOWER(contract_address) = LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66') THEN balance_native
                ELSE 0
                END
            ) AS treasury_native
        FROM {{ ref('fact_maple_treasury') }}
        GROUP BY 1
    )
    , net_treasury AS (
        SELECT
            date,
            SUM(balance) AS net_treasury,
            SUM(balance_native) AS net_treasury_native
        FROM {{ ref('fact_maple_treasury') }}   
        WHERE LOWER(contract_address) <> LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66')
        GROUP BY 1
    )
    , treasury_native AS (
        SELECT
            date,
            SUM(balance_native) AS own_token_treasury_native,
            SUM(balance) AS own_token_treasury
        FROM {{ ref('fact_maple_treasury') }}
        WHERE LOWER(contract_address) = LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66')
        GROUP BY 1
    )
    , market_data AS (
        {{ get_coingecko_metrics('maple')}}
    )
    , tokenholders AS (
        SELECT * FROM {{ ref('fact_maple_tokenholder_count')}}
    )
    , supply_data AS (
        SELECT
            date,
            total_supply_native,
            issued_supply_native,
            circulating_supply_native
        FROM {{ ref('fact_maple_supply')}}
    )
    , buybacks AS (
        SELECT * FROM {{ ref('fact_maple_buybacks')}}
    )
    , emissions AS (
        SELECT * FROM {{ ref('fact_maple_emissions')}}
    )
    , staked_syrup AS (
        SELECT * FROM {{ ref('fact_maple_staked_syrup')}}
    )
    , usage_ratios AS (
        SELECT
            date
            , AVG(utilization) AS utilization_ratio
            , AVG(capital_efficiency) AS capital_efficiency
            , AVG(xirr_30day) AS apy_30day
            , AVG(xirr_7day) AS apy_7day
        FROM {{ ref('fact_maple_usage_ratios') }}
        GROUP BY 1
    )
    , deposits AS (
        SELECT
            date
            , AVG(deposit) AS mean_deposit
            , AVG(withdrawal) AS mean_withdrawal
            , MEDIAN(deposit) AS median_deposit
            , MEDIAN(withdrawal) AS median_withdrawal
        FROM {{ ref('fact_maple_net_deposits') }}
        GROUP BY 1
    )

SELECT 
    date_spine.date
    , 'maple' AS artemis_id

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , tokenholders.token_holder_count
    , tvl.tvl AS lending_tvl
    , tvl.tvl 
    , tvl.tvl AS lending_deposits
    , tvl.outstanding_supply AS lending_loans
    , COALESCE(tvl.outstanding_supply, 0) + COALESCE(tvl.tvl, 0) AS lending_loan_capacity
    , COALESCE(tvl.tvl, 0) - COALESCE(tvl.outstanding_supply, 0) AS lending_borrowing_capacity

    -- Fee Data
    , COALESCE(fees.interest_fees, 0) AS interest_fees
    , COALESCE(fees.platform_service_fees, 0) AS platform_service_fees
    , COALESCE(fees.delegate_service_fees, 0) AS delegate_service_fees
    , COALESCE(fees.platform_management_fees, 0) AS platform_management_fees
    , COALESCE(fees.delegate_management_fees, 0) AS delegate_management_fees
    , COALESCE(fees.platform_service_fees, 0) + COALESCE(fees.platform_management_fees, 0) AS platform_fees
    , COALESCE(fees.delegate_service_fees, 0) + COALESCE(fees.delegate_management_fees, 0) AS delegate_fees
    , COALESCE(fees.interest_fees, 0) + COALESCE(fees.platform_service_fees, 0) + COALESCE(fees.delegate_service_fees, 0) + COALESCE(fees.platform_management_fees, 0) + COALESCE(fees.delegate_management_fees, 0) AS fees
    , COALESCE(fees.interest_fees, 0) AS lp_fee_allocation
    , COALESCE(fees.platform_management_fees, 0) + COALESCE(fees.platform_service_fees, 0) AS treasury_fee_allocation
    , COALESCE(fees.delegate_management_fees, 0) + COALESCE(fees.delegate_service_fees, 0) AS other_fee_allocation -- We can coalesce all the fees here as fees aren't expected to be non-zero everyday
    , COALESCE(buybacks.buybacks_native, 0) AS buybacks_native
    , COALESCE(buybacks.buybacks_native, 0) * market_data.price AS buybacks

    -- Fees
    , revenues.revenue AS revenue
    , revenues.revenue AS passive_revenue
    , COALESCE(token_incentives.token_incentives, 0) AS token_incentives
    , COALESCE(token_incentives.token_incentives, 0) AS total_expenses
    , COALESCE(revenue, 0) - COALESCE(token_incentives.token_incentives, 0) AS earnings

    -- Treasury Data
    , treasury.treasury
    , net_treasury.net_treasury
    , treasury_native.own_token_treasury

    --Supply Data
    , supply_data.total_supply_native AS total_supply_native
    , supply_data.issued_supply_native AS outstanding_supply_native
    , supply_data.circulating_supply_native AS circulating_supply_native
    , emissions.emissions_native AS gross_emissions_native
    , COALESCE(emissions.emissions_native, 0) * COALESCE(market_data.price, 0) AS gross_emissions

    --Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Bespoke Data
    , usage_ratios.utilization_ratio
    , usage_ratios.capital_efficiency
    , usage_ratios.apy_30day
    , usage_ratios.apy_7day
    , COALESCE(deposits.mean_deposit, 0) AS mean_deposit
    , COALESCE(deposits.mean_withdrawal, 0) AS mean_withdrawal
    , COALESCE(deposits.median_deposit, 0) AS median_deposit
    , COALESCE(deposits.median_withdrawal, 0) AS median_withdrawal
    , staked_syrup.total_staked_native AS total_staked_native
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN market_data USING(date)
LEFT JOIN fees USING(date)
LEFT JOIN revenues USING(date)
LEFT JOIN token_incentives USING(date)
LEFT JOIN tvl USING(date)
LEFT JOIN treasury USING(date)
LEFT JOIN treasury_native USING(date)
LEFT JOIN net_treasury USING(date)
LEFT JOIN tokenholders USING(date)
LEFT JOIN supply_data USING(date)
LEFT JOIN buybacks USING(date)
LEFT JOIN emissions USING(date)
LEFT JOIN staked_syrup USING(date)
LEFT JOIN usage_ratios USING(date)
LEFT JOIN deposits USING(date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())