{{
    config(
        materialized="incremental",
        snowflake_warehouse="STORY",
        database="story",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}


WITH fundamental_data AS (
    SELECT
        date,
        txns,
        daa AS dau,
        fees_native,
        fees
    FROM {{ ref("fact_story_fundamental_metrics") }}
)
, issued_supply_metrics AS (
    SELECT
        date,
        total_supply + cumulative_ip_burned AS max_supply_native,
        total_supply AS total_supply_native,
        total_ip_burned AS native_burns,
        revenue,
        issued_supply AS issued_supply_native,
        circulating_supply AS circulating_supply_native
    FROM {{ ref('fact_story_issued_supply_and_float') }}
)
, story_market_data as (
    {{ get_coingecko_metrics('story-2') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'fundamental_data',
            'issued_supply_metrics',
            'story_market_data'
        ]
    ) }}
)

SELECT
    date_spine.date,
    'story' as artemis_id,

    --Market Data
    story_market_data.price,
    story_market_data.market_cap as mc,
    story_market_data.fdmc,
    story_market_data.token_volume,

    --Usage Data
    fundamental_data.txns,
    fundamental_data.dau,

    --Fee Data
    fundamental_data.fees_native,
    fundamental_data.fees,

    --Financial Statments
    issued_supply_metrics.revenue as passive_revenue,
    issued_supply_metrics.revenue,

    --Supply Data
    issued_supply_metrics.max_supply_native,
    issued_supply_metrics.total_supply_native,
    issued_supply_metrics.native_burns,
    issued_supply_metrics.issued_supply_native as outstanding_supply_native,
    issued_supply_metrics.circulating_supply_native,


    sysdate() as created_on,
    sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN issued_supply_metrics USING (date)
LEFT JOIN story_market_data USING (date)
WHERE TRUE
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
