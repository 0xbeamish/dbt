{{
    config(
        materialized="incremental",
        snowflake_warehouse="TEMPO_ANDANTINO",
        database="tempo_andantino",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    fundamental_data AS (
        SELECT
            date
            , txns
            , dau
            , fees_native
            , base_fees_native
            , priority_fees_native
        FROM {{ ref("fact_tempo_andantino_fundamental_metrics") }}
    )
    , new_tokens AS (
        SELECT 
            DATE(block_timestamp) as date
            , COUNT(DISTINCT token) AS tokens_created
        FROM {{ ref("fact_tempo_andantino_new_tokens") }}
        GROUP BY 1
    )
    , date_spine as (
        SELECT 
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE 1=1 
            AND date >= '2025-12-09' --Launch date for testnet
            AND date < to_date(sysdate())
    )
SELECT
    ds.date
    , 'tempo_andantino' AS artemis_id

    -- Usage Data
    , f.txns
    , f.dau
    , f.fees_native
    , f.base_fees_native
    , f.priority_fees_native
    , f.fees_native AS fees
    , f.base_fees_native AS passive_revenue
    , f.priority_fees_native AS active_revenue
    , f.fees_native AS revenue
    , nt.tokens_created
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
LEFT JOIN fundamental_data f USING (date)
LEFT JOIN new_tokens nt USING (date)
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
AND ds.date < to_date(sysdate())