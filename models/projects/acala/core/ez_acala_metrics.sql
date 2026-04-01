{{
    config(
        materialized="incremental",
        snowflake_warehouse="ACALA",
        database="acala",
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
            date, chain, daa, mau, wau, txns, fees_native, fees_usd as fees, fees_native * .2 as revenue_native, fees_usd * .2 as revenue
        from {{ ref("fact_acala_fundamental_metrics") }}
    )
    , price_data as ({{ get_coingecko_metrics("acala") }})
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between '2021-12-18' and to_date(sysdate())
    )
select
    d.date
    , 'acala' as artemis_id

    --Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc

    --Usage Data
    , fundamental_data.daa AS chain_dau
    , fundamental_data.daa AS dau
    , fundamental_data.wau AS chain_wau
    , fundamental_data.wau AS wau
    , fundamental_data.mau AS chain_mau
    , fundamental_data.mau AS mau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns AS txns

    --Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees as chain_fees
    , fundamental_data.fees

    --Fee Allocation
    , fundamental_data.revenue AS burned_fee_allocation

    --Financial Statements
    , fundamental_data.revenue as passive_revenue -- ACA is burned 
    , fundamental_data.revenue AS revenue
    , fundamental_data.revenue_native AS revenue_native 

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine d
left join fundamental_data using(date)
left join price_data on fundamental_data.date = price_data.date
where true
{{ ez_metrics_incremental("d.date", backfill_date, custom_healing_days=2) }} -- Parity data lands 1-2 days late
and d.date < to_date(sysdate())

