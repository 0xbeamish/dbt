{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="dim_chart_of_accounts"
    )
}}

SELECT
    a.value:account_id::string as account_id,
    a.value:primary_label::string as primary_label,
    a.value:secondary_label::string as secondary_label,
    a.value:account_label::string as account_label,
    a.value:category_label::string as category_label,
    a.value:subcategory_label::string as subcategory_label
FROM
{{ source('PROD_LANDING', 'raw_maker_chart_of_accounts')}},
lateral flatten(input => parse_json(source_json)) a
QUALIFY ROW_NUMBER() OVER (PARTITION BY a.value:account_id::string ORDER BY extraction_date desc) = 1