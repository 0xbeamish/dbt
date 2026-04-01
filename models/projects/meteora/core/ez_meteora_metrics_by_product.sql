{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_product",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with meteora_data as (
    SELECT
        date,
        type as product,
        dau,
        volume,
        tvl,
        fees
    FROM {{ ref("fact_meteora_metrics") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['meteora_data'], column_name='product') }}
)

select
    date_spine.date
    , date_spine.product
    , meteora_data.dau
    , meteora_data.volume
    , meteora_data.tvl
    , meteora_data.fees
from date_spine
left join meteora_data using (date, product)
