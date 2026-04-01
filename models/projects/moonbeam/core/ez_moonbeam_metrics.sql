{{
    config(
        materialized="incremental",
        snowflake_warehouse="MOONBEAM",
        database="moonbeam",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date, 
            txns,
            daa, 
            fees_native, 
            fees_usd
        from {{ ref("fact_moonbeam_fundamental_metrics") }}
    ),
    price_data as ({{ get_coingecko_metrics('moonbeam') }})
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between '2021-12-18' and to_date(sysdate())
    )
        
select
    d.date
    , 'moonbeam' as artemis_id

    -- Market Data
    , price
    , market_cap as market_cap
    , fdmc
    , token_volume

    --Usage Data
    , daa as chain_dau
    , daa as dau
    , txns as chain_txns
    , txns
    
    --Fee Data
    , fees_native as fees_native
    , fees_usd as fees
    
    --Token Turnover/Other Data
    , token_turnover_circulating
    , token_turnover_fdv
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine d
left join fundamental_data f using(date)
left join price_data using(date)
where true
{{ ez_metrics_incremental('d.date', backfill_date, custom_healing_days=2) }} -- Parity data lands 1-2 days late
and d.date < to_date(sysdate())
