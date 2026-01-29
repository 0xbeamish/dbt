{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID",
        database="fluid",
        schema="core",
        alias="ez_metrics_by_token",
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
            , amount_native
            , amount
        from {{ ref("fact_fluid_buybacks") }}
    )
    , date_token_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics', 'fluid_buybacks'], column_name='token') }}
    )
    
select
    dts.date
    , 'fluid' as artemis_id
    , dts.token
    -- Standardized Metrics

    -- Lending Metrics
    , lm.total_borrow as lending_loans
    , lm.total_supply as lending_loan_capacity
    , lm.total_supply as lending_deposits
    , lm.total_supply - lm.total_borrow as tvl
    
    -- Fee Metrics
    , lm.interest_fees as interest_fees

    -- Buybacks (fact model fills 0s for non-buyback days)
    , fb.amount_native as buybacks_native
    , fb.amount as buybacks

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
where {{ filter_null_metrics(['lm', 'fb']) }}
    and dts.date < to_date(sysdate())
