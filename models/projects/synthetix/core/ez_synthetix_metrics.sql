{{
    config(
        materialized="incremental",
        snowflake_warehouse="SYNTHETIX",
        database="synthetix",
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

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2022-03-18'
        AND date < to_date(sysdate())
    )
    , trading_volume_data AS (
        SELECT date, trading_volume
        FROM {{ ref("fact_synthetix_trading_volume") }}
    )
    , unique_traders_data AS (
        SELECT date, unique_traders
        FROM {{ ref("fact_synthetix_unique_traders") }}
    )
    , tvl AS (
        SELECT 
            date
            , SUM(balance_raw) AS tvl_raw
            , SUM(balance_native) AS tvl_native
            , SUM(balance) AS tvl
        FROM {{ ref("fact_synthetix_tvl_by_token_and_chain") }}
        GROUP BY 1 
    )
    , token_holders AS (
        SELECT
            date,
            SUM(token_holder_count) AS token_holder_count
        FROM {{ ref('fact_synthetix_tokenholders_by_chain') }}
        GROUP BY 1
    )
    , fees AS (
        SELECT
            date,
            SUM(fees_usd) AS fees,
            SUM(fees_native) AS fees_native
        FROM {{ ref('fact_synthetix_fees_by_token_and_chain') }}
        GROUP BY 1
    )
    , token_incentives as (
        SELECT
            date,
            SUM(token_incentives) AS token_incentives
        FROM {{ ref("fact_synthetix_token_incentives_by_chain") }}
        GROUP BY 1
    )
    , treasury AS (
        SELECT 
            date
            , SUM(treasury) AS treasury
            , SUM(treasury_native) AS treasury_native
            , SUM(net_treasury) AS net_treasury
            , SUM(net_treasury_native) AS net_treasury_native
            , SUM(own_token_treasury) AS own_token_treasury
            , SUM(own_token_treasury_native) AS own_token_treasury_native
        FROM {{ ref('ez_synthetix_metrics_by_token') }}
        GROUP BY 1
    )
    , token_cashflow AS (
        SELECT
            date,
            SUM(fee_allocation) AS token_cashflow
        FROM {{ ref("fact_synthetix_token_cashflow_by_token_and_chain") }}
        GROUP BY 1
    )
    , service_cashflow as (
        SELECT
            date,
            SUM(service_cashflow) AS service_cashflow
        FROM {{ ref("fact_synthetix_service_cashflow_by_token_and_chain") }}
        GROUP BY 1
    )
    , treasury_cashflow as (
        SELECT
            date,
            SUM(treasury_cashflow) AS treasury_cashflow
        FROM {{ ref("fact_synthetix_treasury_cashflow_by_token_and_chain") }}
        GROUP BY 1
    )
    , fee_sharing_cashflow AS (
        SELECT
            date,
            SUM(fee_sharing_fee_allocation) AS fee_sharing_fee_allocation
        FROM {{ ref("fact_synthetix_fee_sharing_cashflow_by_token_and_chain") }}
        GROUP BY 1
    )
    , mints AS (
        SELECT 
            date, 
            SUM(mints) AS mints, 
            SUM(mints_native) AS mints_native
        FROM {{ ref("fact_synthetix_snx_mints") }}
        GROUP BY 1
    )
    , market_data AS (
        {{ get_coingecko_metrics('havven') }}
    )

SELECT
    date_spine.date
    , 'synthetix' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price AS price
    , market_data.market_cap AS market_cap
    , market_data.fdmc AS fdmc
    , market_data.token_volume AS token_volume

    -- Usage Data
    , unique_traders AS perp_dau
    , unique_traders AS dau
    , tvl AS perp_tvl
    , tvl AS tvl

    -- Fee Data
    , fees.fees_native AS fees_native
    , fees.fees AS perp_fees
    , fees.fees AS fees
    , token_cashflow AS tokenholder_fee_allocation
    , service_cashflow AS lp_fee_allocation
    , treasury_cashflow AS dao_fee_allocation
    , fee_sharing_fee_allocation AS staking_fee_allocation

    -- Financial Statements
    , COALESCE(token_cashflow, 0) + COALESCE(treasury_cashflow, 0) passive_revenue
    , COALESCE(fee_sharing_fee_allocation, 0) as active_revenue
    , COALESCE(token_cashflow, 0) + COALESCE(treasury_cashflow, 0) + COALESCE(fee_sharing_fee_allocation, 0) AS revenue
    , token_incentives AS token_incentives
    , COALESCE(revenue, 0) - COALESCE(token_incentives,0) AS earnings

    -- Treasury Data
    , treasury.treasury AS treasury
    , treasury.net_treasury AS net_treasury
    , treasury.own_token_treasury AS own_token_treasury

    -- Supply Metrics
    , mints_native AS gross_emissions_native

    -- Turnover Metrics
    , market_data.token_turnover_circulating AS token_turnover_circulating
    , market_data.token_turnover_fdv AS token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN unique_traders_data USING (date)
LEFT JOIN trading_volume_data USING (date)
LEFT JOIN tvl USING (date)
LEFT JOIN fees USING (date)
LEFT JOIN token_incentives USING (date)
LEFT JOIN treasury USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN token_holders USING (date)
LEFT JOIN token_cashflow USING (date)
LEFT JOIN service_cashflow USING (date)
LEFT JOIN treasury_cashflow USING (date)
LEFT JOIN fee_sharing_cashflow USING (date)
LEFT JOIN mints USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
