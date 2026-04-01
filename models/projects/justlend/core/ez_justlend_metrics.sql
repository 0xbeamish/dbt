{{
    config(
        materialized="incremental",
        snowflake_warehouse="JUSTLEND",
        database="justlend",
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

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-05-01' AND date < to_date(sysdate())
    )
    , justlend_key_lending_metrics AS (
        SELECT
            date
            , SUM(borrows_usd) as outstanding_supply
            , SUM(supply_usd) as net_deposits
            , net_deposits - outstanding_supply as tvl
        FROM {{ref("fact_justlend_tron_lending_daily")}}
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'justlend' AS artemis_id

    -- Standardized Metrics

    -- Usage Data
    , justlend_key_lending_metrics.outstanding_supply AS lending_loans
    , justlend_key_lending_metrics.net_deposits AS lending_deposits
    , coalesce(justlend_key_lending_metrics.outstanding_supply, 0) + coalesce(justlend_key_lending_metrics.tvl, 0) AS lending_loan_capacity
    , justlend_key_lending_metrics.tvl AS lending_tvl
    , justlend_key_lending_metrics.tvl AS tvl

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN justlend_key_lending_metrics USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
