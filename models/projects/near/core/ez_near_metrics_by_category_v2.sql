-- depends_on: {{ ref("ez_near_metrics_by_subcategory") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="NEAR",
        database="near",
        schema="core",
        alias="ez_metrics_by_category_v2",
        tags=["ez_metrics"],
    )
}}

{{ get_fundamental_data_for_chain_by_category_v2("near") }}
