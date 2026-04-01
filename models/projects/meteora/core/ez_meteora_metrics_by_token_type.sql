{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with meteora_data as (
    SELECT
        date,
        token_type,
        volume
    FROM {{ ref("fact_meteora_metrics_by_token_type") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['meteora_data'], column_name='token_type') }}
)

select
    date_spine.date
    , date_spine.token_type
    , meteora_data.volume
from date_spine
left join meteora_data using (date, token_type)
