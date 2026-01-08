{{   
    config(
        materialized="incremental",
        snowflake_warehouse="KAICHING",
        database="KAICHING",
        schema="core",
        alias="ez_retention_metrics",
        tags=["ez_metrics"],
        unique_key=["cohort_month", "month_number"]
    ) 
}}

SELECT * FROM {{ ref("fact_kaiching_retention") }}
