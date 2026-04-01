{{
    config(
        materialized="table",
        snowflake_warehouse="INJECTIVE",
        database="injective",
        schema="core",
        alias="ez_metrics_by_contract_v2",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}
with source_data as (
    SELECT
    * EXCLUDE date,
    TO_TIMESTAMP_NTZ(date) AS date,
    null AS real_users
    FROM {{ source('PROD_LANDING', 'ez_injective_metrics_by_contract_v2') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['source_data']) }}
)
SELECT
    date_spine.date
    , source_data.* EXCLUDE date
from date_spine
left join source_data using (date)