{{
    config(
        materialized="incremental",
        snowflake_warehouse="NASDAQ100",
        database="nasdaq100",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

select
    date
    , 'nasdaq100' as artemis_id
    , market_cap as mc
    , enterprise_value as eq_ev
    , pe_ratio as eq_price_to_earnings
    , forward_pe_ratio as eq_forward_price_to_earnings
    , peg_ratio as eq_price_to_earnings_growth
    , ps_ratio as eq_price_to_sales
    , pb_ratio as eq_price_to_book
    , ev_to_revenue as eq_ev_to_sales
    , ev_to_ebitda as eq_ev_to_ebitda

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_nasdaq100_metrics_multiples') }}
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())