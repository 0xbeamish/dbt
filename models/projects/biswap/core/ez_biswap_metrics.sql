{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        on_schema_change="append_new_columns",
        full_refresh=var("full_refresh", false),
        snowflake_warehouse="X_SMALL",
        database="biswap",
        schema="core",
        alias="ez_metrics",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
    ** Disabled since protocol is no longer active
    
    BiSwap Easy Metrics (Aggregated)

    Daily TVL metrics for BiSwap aggregated across all supported chains.

    Data Source: DefiLlama API via Modal pipeline
    Currently supported chains: BSC (primary), plus any other chains with deployment

    For chain-specific breakdown, see ez_biswap_metrics_by_chain
*/

{% set backfill_date = var("backfill_date", none) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-01-01' AND date < TO_DATE(SYSDATE())
    ),

    tvl_by_chain AS (
        SELECT
            date,
            SUM(tvl) AS tvl
        FROM {{ ref("fact_biswap_tvl") }}
        GROUP BY date
    )

SELECT
    date_spine.date,
    'biswap' AS artemis_id,
    tvl_by_chain.tvl,
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM date_spine
LEFT JOIN tvl_by_chain USING (date)
WHERE TRUE
    {{ ez_metrics_incremental('date_spine.date', backfill_date) }}
    AND date_spine.date < TO_DATE(SYSDATE())
