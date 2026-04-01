{{
    config(
        materialized="table",
        snowflake_warehouse="INJECTIVE",
        database="injective",
        schema="core",
        alias="ez_metrics_by_application_v2",
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH 
    source_data AS (
        SELECT
        * EXCLUDE date,
        TO_TIMESTAMP_NTZ(date) AS date,
        null AS contract_count,
        null AS real_users
        FROM {{ source('PROD_LANDING', 'ez_injective_metrics_by_application_v2') }}
    )

    , date_spine AS (
        {{ custom_date_spine(ctes_list=['source_data']) }}
    )
SELECT
    date_spine.date
    , source_data.* EXCLUDE date
from date_spine
left join source_data using (date)