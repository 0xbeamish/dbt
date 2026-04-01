{{   
    config(
        materialized="incremental",
        snowflake_warehouse="KAICHING",
        database="KAICHING",
        schema="core",
        alias="ez_retention_metrics",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        unique_key=["cohort_month", "month_number"]
    ) 
}}

SELECT * FROM {{ ref("fact_kaiching_retention") }}
