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
            , sum(total_supply) - sum(total_borrow) as available_liquidity
        from {{ ref("fact_fluid_lending_metrics_by_token") }}
        group by 1,2
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics'], column_name='token') }}
    )
    
select 
    ds.date
    , 'fluid' as artemis_id
    , lm.token
    -- Standardized Metrics

    -- Lending Metrics
    , lm.total_borrow
    , lm.total_supply
    
    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join lending_metrics lm using (date, token)
where true
and ds.date < to_date(sysdate())
