{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        tags=["ai_agent_enabled", "production"]
    )
}}

with 
    lending_metrics as (
        select
            date
            , token_symbol as token
            , sum(total_borrow) as total_borrow
            , sum(total_supply) as total_supply
            , sum(interest_fees) as interest_fees
        from {{ ref("fact_fluid_lending_metrics_by_token") }}
        group by 1,2
    )
    , fluid_buybacks as (
        select
            date
            , 'FLUID' as token  -- Buybacks are protocol-level, assigned to FLUID token
            , amount_native as buybacks_native
            , amount as buybacks
        from {{ ref("fact_fluid_buybacks") }}
    )
    , fluid_token_incentives as (
        select
            date
            , 'FLUID' as token  -- Token incentives are protocol-level, assigned to FLUID token
            , amount_raw as token_incentives_native
            , amount_usd as token_incentives
        from {{ ref("fact_fluid_token_incentives") }}
    )
    , date_token_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics', 'fluid_buybacks', 'fluid_token_incentives'], column_name='token') }}
    )
    
select
    dts.date
    , 'fluid' as artemis_id
    , dts.token
    -- Standardized Metrics

    -- Lending Metrics
    , lm.total_borrow as lending_loans
    , lm.total_supply as lending_loan_capacity
    , coalesce(lm.total_supply, 0) - coalesce(lm.total_borrow, 0) as lending_borrowing_capacity
    , lm.total_supply as lending_deposits
    , lm.total_supply - lm.total_borrow as tvl

    -- Fee Metrics
    , lm.interest_fees as interest_fees

    -- Buybacks (protocol-level, only for FLUID token)
    , fb.buybacks_native
    , fb.buybacks

    -- Token Incentives (protocol-level, only for FLUID token)
    , fti.token_incentives_native
    , fti.token_incentives

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_token_spine dts
left join lending_metrics lm
    on dts.date = lm.date
    and dts.token = lm.token
left join fluid_buybacks fb
    on dts.date = fb.date
    and dts.token = fb.token
left join fluid_token_incentives fti
    on dts.date = fti.date
    and dts.token = fti.token
where {{ filter_null_metrics(['lm', 'fb', 'fti']) }}
    and dts.date < to_date(sysdate())
