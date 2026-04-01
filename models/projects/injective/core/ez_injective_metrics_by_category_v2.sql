{{
    config(
        materialized="table",
        snowflake_warehouse="INJECTIVE",
        database="injective",
        schema="core",
        alias="ez_metrics_by_category_v2",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with source_data as (
    SELECT
        * EXCLUDE date,
        TO_TIMESTAMP_NTZ(date) AS date,
        null AS contract_count,
        null AS real_users
    FROM {{ source('PROD_LANDING', 'ez_injective_metrics_by_category_v2') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['source_data'], column_name='category') }}
)

select
    date_spine.date
    , date_spine.category
    , 'injective' as chain
    , source_data.txns
    , source_data.dau
    , source_data.returning_users
    , source_data.new_users
    , source_data.gas
    , source_data.gas_usd
    , source_data.contract_count
    , source_data.real_users
from date_spine
left join source_data using (date, category)
