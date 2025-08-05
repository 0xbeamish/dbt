{{
    config(
        materialized="incremental"
        , snowflake_warehouse="GOLDFINCH"
        , database="goldfinch"
        , schema="core"
        , alias="ez_metrics"
        , incremental_strategy="merge"
        , unique_key="date"
        , on_schema_change="append_new_columns"
        , merge_update_columns=var("backfill_columns", [])
        , merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none
        , full_refresh=var("full_refresh", false)
        , tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date < to_date(sysdate()) AND date >= '2020-01-02'
    )
    , fees_tvl_metrics AS (
        SELECT
            date
            , SUM(COALESCE(interest_fees, 0)) AS interest_fees -- Total interest fees paid by borrowers
            , SUM(COALESCE(supply_side_fees, 0)) AS supply_side_fees -- Net interest received by depositors
            , SUM(COALESCE(interest_revenue, 0)) AS interest_revenue -- Interest revenue only
            , SUM(COALESCE(withdrawal_revenue, 0)) AS withdrawal_revenue -- Withdrawal revenue only
            , AVG(COALESCE(net_deposits, 0)) AS net_deposits
            , AVG(COALESCE(tvl, 0)) AS tvl
        FROM {{ ref('fact_goldfinch_metrics') }}
        GROUP BY date
    )
    , token_incentives_cte as (
        SELECT
            date
            , SUM(amount_usd) AS token_incentives
        FROM {{ ref('fact_goldfinch_token_incentives') }}
        GROUP BY date
    )
    , treasury AS (
        SELECT
            date
            , SUM(COALESCE(treasury, 0)) AS treasury
            , SUM(COALESCE(treasury_native, 0)) AS treasury_native
            , SUM(COALESCE(net_treasury, 0)) AS net_treasury
            , SUM(COALESCE(net_treasury_native, 0)) AS net_treasury_native
            , SUM(COALESCE(own_token_treasury, 0)) AS own_token_treasury
            , SUM(COALESCE(own_token_treasury_native, 0)) AS own_token_treasury_native
        FROM {{ ref('ez_goldfinch_metrics_by_token') }}
        GROUP BY date
    )
    , market_data AS ({{ get_coingecko_metrics("goldfinch") }})
    , token_holder_data AS (
        SELECT
            date
            , token_holder_count
        from {{ ref("fact_goldfinch_tokenholders")}}
    )

SELECT
    date_spine.date as date
    , 'goldfinch' as artemis_id
    
    -- Standardized Metrics

    -- Market Data
    , md.price
    , md.market_cap
    , md.fdmc
    , md.token_volume

    -- Usage Data
    , m.net_deposits AS lending_deposits
    , m.tvl AS lending_loans
    , m.tvl AS lending_loan_capacity
    , m.tvl AS lending_tvl -- TODO: This is not the same as the TVL in the market data
    , m.tvl as tvl
    , th.token_holder_count

    -- Fee Data
    , m.interest_fees
    , m.withdrawal_revenue as withdrawal_fees
    , COALESCE(m.interest_fees, 0) + COALESCE(m.withdrawal_revenue, 0) AS fees
    , m.supply_side_fees AS lp_fee_allocation
    , COALESCE(m.interest_revenue, 0) + COALESCE(m.withdrawal_revenue, 0) AS treasury_fee_allocation 
        -- This is cashflow to the DAO-controlled treasury
    
    -- Financial Statements
    , COALESCE(m.interest_revenue, 0) + COALESCE(m.withdrawal_revenue, 0) AS revenue
    , COALESCE(ti.token_incentives, 0) AS token_incentives
    , COALESCE(revenue, 0) - COALESCE(token_incentives, 0) AS earnings

    -- Treasury Data
    , t.treasury
    , t.net_treasury
    , t.own_token_treasury

    -- Turnover Metrics
    , md.token_turnover_circulating
    , md.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fees_tvl_metrics m USING (date)
LEFT JOIN token_incentives_cte ti USING (date)
LEFT JOIN treasury t USING (date)
LEFT JOIN token_holder_data th USING (date)
LEFT JOIN market_data md USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())

