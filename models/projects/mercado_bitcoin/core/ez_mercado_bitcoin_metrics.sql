
{{
    config(
        materialized="incremental",
        snowflake_warehouse="MERCADO_BITCOIN",
        database="mercado_bitcoin",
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

with hardcoded_vals as (
    select
        *
        from (values
            (date '2025-11-30', 174556054)
        ) as hardcoded_vals(date, lending_loans)
)
SELECT
    date
    , 'mercado_bitcon' as artemis_id
    , lending_loans
    , sysdate() as created_on
    , sysdate() as modified_on
from hardcoded_vals
where true
{{ ez_metrics_incremental('hardcoded_vals.date', backfill_date) }}
and date < to_date(sysdate())
