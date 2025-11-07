{{
    config(
        materialized="incremental",
        snowflake_warehouse="FLUID",
        database="fluid",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with 
    lending_metrics as (
        select 
            date
            , sum(total_borrow) as total_borrow
            , sum(total_supply) as total_supply
            -- , sum(total_supply) - sum(total_borrow) as total_supply
        from {{ ref("fact_fluid_lending_metrics_by_token") }}
        group by 1
    )
    , market_metrics as (
        {{ get_coingecko_metrics('instadapp')}}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics', 'market_metrics']) }}
    )
    
select 
    ds.date
    
    -- Standardized Metrics

    -- Market Metrics
    , mm.price
    , mm.market_cap
    , mm.token_volume
    , mm.fdmc

    -- Lending Metrics
    , lm.total_borrow as lending_loans
    , lm.total_supply as lending_loan_capacity
    
    -- Other Metrics
    , mm.token_turnover_circulating
    , mm.token_turnover_fdv
    

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join lending_metrics lm using(date)
left join market_metrics mm using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
