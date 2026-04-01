{{
    config(
        snowflake_warehouse="JUSTSTABLE",
        database="juststable",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

SELECT
    date
    , artemis_id
    , 'tron' AS chain
    , tvl
FROM {{ ref("ez_juststable_metrics") }}
WHERE date < to_date(sysdate())
