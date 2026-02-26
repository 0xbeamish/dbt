{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID",
        database="fluid",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled"]
    )
}}

with 
    lending_metrics as (
        select 
            date
            , chain
            , sum(total_borrow) as total_borrow
            , sum(total_supply) as total_supply
            , sum(interest_fees) as interest_fees
        from {{ ref("fact_fluid_lending_metrics_by_token") }}
        group by 1,2
    )
    , spot_metrics as (
        select
            date
            , chain
            , sum(spot_txns) as spot_txns
            , sum(spot_dau) as spot_dau
            , sum(spot_volume) as spot_volume
        from {{ ref("fact_fluid_spot_metrics") }}
        group by 1,2
    )
    , fluid_buybacks as (
        select
            date
            , 'ethereum' as chain  -- FLUID buybacks are Ethereum-only; will need updating if buybacks occur on other chains
            , amount_native
            , amount
        from {{ ref("fact_fluid_buybacks") }}
    )
    , date_chain_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics', 'spot_metrics', 'fluid_buybacks'], column_name='chain') }}
    )
    
select 
    dcs.date
    , 'fluid' as artemis_id
    , dcs.chain

    -- Standardized Metrics

    -- Lending Metrics
    , lm.total_borrow as lending_loans
    , lm.total_supply as lending_loan_capacity
    , lm.total_supply as lending_deposits
    , lm.total_supply - lm.total_borrow as tvl

    -- Spot Metrics
    , sm.spot_txns as spot_txns
    , sm.spot_dau as spot_dau
    , sm.spot_volume as spot_volume

    -- Fee Metrics
    , lm.interest_fees as interest_fees

    -- Buybacks (fact model fills 0s for non-buyback days)
    , fb.amount_native as buybacks_native
    , fb.amount as buybacks

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_chain_spine dcs
left join lending_metrics lm using (date, chain)
left join spot_metrics sm using (date, chain)
left join fluid_buybacks fb using (date, chain)
where {{ filter_null_metrics(['lm', 'sm', 'fb']) }}
and dcs.date < to_date(sysdate())
