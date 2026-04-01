{{
    config(
        materialized="incremental",
        snowflake_warehouse="LIVEPEER",
        database="livepeer",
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

with market_data as (
    {{ get_coingecko_metrics("livepeer") }}
),
revenue as (
    SELECT
        date,
        sum(fees) as fees
    FROM {{ ref("fact_livepeer_revenue") }}
    GROUP BY 1
),
date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'market_data',
            'revenue'
        ]
    ) }}
)
SELECT
    date_spine.date,
    'livepeer' as artemis_id,

    -- Standardized Metrics

    -- Market Metrics
    market_data.price,
    market_data.market_cap,
    market_data.fdmc,
    market_data.token_volume,

    -- Fee Metrics
    revenue.fees,

    -- Other Metrics
    market_data.token_turnover_circulating,
    market_data.token_turnover_fdv,
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM date_spine
LEFT JOIN market_data USING (date)
LEFT JOIN revenue USING (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())