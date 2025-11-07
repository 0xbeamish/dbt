{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID",
        database="fluid",
        schema="core",
        alias="ez_metrics_by_chain",
    )
}}

with 
    lending_metrics as (
        select 
            date
            , chain
            , sum(total_borrow) as total_borrow
            , sum(total_supply) as total_supply
            , sum(total_supply) - sum(total_borrow) as available_liquidity
        from {{ ref("fact_fluid_lending_metrics_by_token") }}
        group by 1,2
    )
    , date_chain_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics'], column_name='chain') }}
    )
    
select 
    dcs.date
    , 'fluid' as artemis_id
    , dcs.chain

    -- Standardized Metrics

    -- Lending Metrics
    , lm.total_borrow
    , lm.total_supply
    , lm.available_liquidity    

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_chain_spine dcs
left join lending_metrics lm using (date, chain)
where true
and dcs.date < to_date(sysdate())
