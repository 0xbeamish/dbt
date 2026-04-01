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
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with tokenized_metrics as (
    SELECT
        date
        , sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change
        , sum(token_holder_count) as token_holder_count
        , sum(tokenized_market_cap) as tokenized_market_cap
    FROM {{ ref('fact_centrifuge_tokenized_metrics') }}
    GROUP BY 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'tokenized_metrics'
        ]
    ) }}
)

SELECT
    date_spine.date
    , 'janus_henderson' as artemis_id

    -- Standardized Metrics
    , tokenized_metrics.tokenized_market_cap_net_change
    , tokenized_metrics.token_holder_count
    , tokenized_metrics.tokenized_market_cap

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN tokenized_metrics USING (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())