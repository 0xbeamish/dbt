{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRUEFI",
        database="truefi",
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


with hardcoded_data as (
    select
        to_date('2025-11-30') as date
        , 7583568.50 as lending_loans
)

select
    date
    , 'truefi' as artemis_id
    , lending_loans
    , sysdate() as created_on
    , sysdate() as modified_on
from hardcoded_data
where true
{{ ez_metrics_incremental('hardcoded_data.date', backfill_date) }}
and date < to_date(sysdate())
