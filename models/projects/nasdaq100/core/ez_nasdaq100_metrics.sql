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
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with nasdaq_data as (
    select
        date
        , market_cap as mc
        , enterprise_value as eq_ev
        , pe_ratio as eq_price_to_earnings
        , forward_pe_ratio as eq_forward_price_to_earnings
        , peg_ratio as eq_price_to_earnings_growth
        , ps_ratio as eq_price_to_sales
        , pb_ratio as eq_price_to_book
        , ev_to_revenue as eq_ev_to_sales
        , ev_to_ebitda as eq_ev_to_ebitda
    from {{ ref('fact_nasdaq100_metrics_multiples') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'nasdaq_data'
        ]
    ) }}
)

select
    date_spine.date
    , 'nasdaq100' as artemis_id
    , nasdaq_data.mc
    , nasdaq_data.eq_ev
    , nasdaq_data.eq_price_to_earnings
    , nasdaq_data.eq_forward_price_to_earnings
    , nasdaq_data.eq_price_to_earnings_growth
    , nasdaq_data.eq_price_to_sales
    , nasdaq_data.eq_price_to_book
    , nasdaq_data.eq_ev_to_sales
    , nasdaq_data.eq_ev_to_ebitda
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join nasdaq_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())