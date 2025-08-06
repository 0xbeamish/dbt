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
with market_metrics as (
    {{ get_coingecko_metrics('syrup') }}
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
    , platform_fees
    , delegate_fees
    , fees
    , staking_fee_allocation
    , treasury_fee_allocation
    , other_fee_allocation
    , dao_fee_allocation
    , buybacks
    , buybacks_native
    
    -- Fees
    , revenue
    , token_incentives
    , total_expenses
    , earnings

    -- Treasury Data
    , treasury
    , net_treasury
    , own_token_treasury

    --Supply Data
    , premine_unlocks_native
    , gross_emissions_native
    , gross_emissions
    , circulating_supply_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM {{ ref('ez_maple_metrics') }}
left join market_metrics using(date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())
