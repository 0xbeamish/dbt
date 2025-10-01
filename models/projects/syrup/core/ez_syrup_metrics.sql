{{ 
    config(
        materialized='incremental',
        snowflake_warehouse='SYRUP',
        database='SYRUP',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    market_metrics as (
        {{ get_coingecko_metrics('syrup') }}
    )
    , supply_metrics as (
        SELECT
            date
            , total_supply_native
            , issued_supply_native
            , circulating_supply_native
            , gross_emissions_native
        FROM {{ ref('fact_syrup_supply') }}
    )

SELECT
    date
    , 'syrup' as artemis_id
    
    -- Standardized Metrics
    -- Market Metrics
    , market_metrics.price as price
    , market_metrics.token_volume as token_volume
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    
    -- Usage Data
    , token_holder_count
    , lending_tvl
    , tvl 
    , lending_deposits
    , lending_loans
    , lending_loan_capacity

    -- Fee Data
    , interest_fees
    , platform_service_fees
    , delegate_service_fees
    , fees
    , lp_fee_allocation
    , treasury_fee_allocation
    , interest_fees as staking_fee_allocation
    , other_fee_allocation -- We can coalesce all the fees here as fees aren't expected to be non-zero everyday
    , buybacks_native
    , buybacks_native * market_metrics.price AS buybacks
    
    -- Financial Statements
    , treasury_fee_allocation as passive_revenue
    , staking_fee_allocation as active_revenue
    , coalesce(passive_revenue, 0) + coalesce(active_revenue, 0) as revenue
    , token_incentives
    , total_expenses
    , revenue - (token_incentives + total_expenses) as earnings

    -- Treasury Data
    , treasury
    , net_treasury
    , own_token_treasury

    --Supply Data
    , supply_metrics.total_supply_native AS total_supply_native
    , supply_metrics.issued_supply_native AS outstanding_supply_native
    , supply_metrics.circulating_supply_native AS circulating_supply_native
    , supply_metrics.gross_emissions_native AS gross_emissions_native
    , supply_metrics.gross_emissions_native * market_metrics.price AS gross_emissions

    -- Bespoke Data
    , utilization_ratio
    , capital_efficiency
    , apy_30day
    , apy_7day
    , mean_deposit
    , mean_withdrawal
    , median_deposit
    , median_withdrawal
    , total_staked_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM {{ ref('ez_maple_metrics') }}
LEFT JOIN market_metrics USING (date)
LEFT JOIN supply_metrics USING (date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())
