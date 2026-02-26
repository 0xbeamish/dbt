
{{
    config(
        materialized="incremental",
        snowflake_warehouse="FIGR_HELOC",
        database="figr_heloc",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        tags=["ez_metrics", "ai_agent_enabled"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with metrics as (
    select
        date
        , loan_count
        , loan_balance
        , loan_disbursements
        , loan_disbursements_count
        , loan_payments_count
        , loan_payments
        , circulating_supply
    from {{ ref("fact_figr_heloc_fundamental_metrics") }}
)
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= (select min(m.date) from metrics m)
      and date < to_date(sysdate())
)
, market_data as (
    {{ get_coingecko_metrics("figure-heloc") }}
)
select
    date_spine.date
    , 'figr-heloc' as artemis_id

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Standardized Metrics
    , loan_count
    , loan_balance as lending_loans
    , loan_disbursements
    , loan_disbursements_count
    , loan_payments_count
    , loan_payments
    , circulating_supply as tvl

    -- Supply Data
    , circulating_supply
    
    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join metrics using (date)
left join market_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())