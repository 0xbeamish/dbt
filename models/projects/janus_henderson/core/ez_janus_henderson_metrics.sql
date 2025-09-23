{{
    config(
        materialized="incremental",
        snowflake_warehouse="JANUS_HENDERSON",
        database="janus_henderson",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        tags=["ez_metrics"],
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", None) %}

SELECT
    date
    , 'janus_henderson' as artemis_id

    -- Standardized Metrics
    , sum(tokenized_mcap_change) as tokenized_mcap_change
    , sum(token_holder_count) as token_holder_count
    , sum(tokenized_mcap) as tokenized_mcap

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM {{ ref('fact_centrifuge_tokenized_metrics') }}
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())
GROUP BY 1