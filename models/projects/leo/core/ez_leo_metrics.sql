{{
    config(
        materialized="incremental",
        snowflake_warehouse="LEO",
        database="leo",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with 
    date_spine as (
        SELECT * 
        FROM {{ ref("dim_date_spine") }}
        WHERE date < to_date(sysdate()) AND date >= (SELECT MIN(date) FROM {{ ref("fact_leo_revenue") }})
    )
    , leo_revenue as (
        SELECT 
            date, 
            SUM(leo_burn_amount) AS revenue_native
        FROM {{ ref("fact_leo_revenue") }}
        GROUP BY 1
    )
    , leo_supply_metrics as (
        SELECT 
            date, 
            max_supply_native,
            cumulative_burns_native,
            total_supply_native,
            outstanding_supply_native,
            circulating_supply_native,
        FROM {{ ref("fact_leo_supply_metrics") }}
        
    )
    , market_data as (
        {{ get_coingecko_metrics('leo-token') }}
    )
    select 
        date
        , 'leo' as artemis_id

        -- Market Data Metrics
        , price
        , market_cap
        , fdmc
        , token_volume

        -- Fee Allocation Metrics
        , coalesce(revenue_native, 0) AS revenue_native
        , coalesce(revenue_native, 0) AS burns_native
        , coalesce(revenue_native, 0) AS buybacks_native
        , coalesce(revenue_native, 0) * price AS buybacks

        -- Financial Statement Metrics
        , coalesce(revenue_native, 0) * price AS passive_revenue
        , coalesce(revenue_native, 0) * price AS revenue
                
        -- Supply metrics
        , max_supply_native
        , total_supply_native
        , outstanding_supply_native
        , circulating_supply_native

        -- Token Turnover Metrics
        , token_turnover_circulating
        , token_turnover_fdv

        -- timestamp columns
        , sysdate() as created_on
        , sysdate() as modified_on
    from date_spine
    left join leo_revenue using (date)
    left join leo_supply_metrics using (date)
    left join market_data using (date)
    where true
    {{ ez_metrics_incremental('date', backfill_date) }}
    and date < to_date(sysdate())