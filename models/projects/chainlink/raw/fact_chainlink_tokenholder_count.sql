{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="CHAINLINK",
        database="chainlink",
        schema="raw",
        alias="fact_tokenholder_count",
    )
}}

SELECT
    date,
    COUNT(*) AS tokenholder_count
FROM {{ ref('fact_chainlink_address_balances') }}
WHERE
    balance_native > 0
{% if is_incremental() -%}
    and DATE(date) >= DATEADD('DAY', -3, (SELECT MAX(date) FROM {{ this }}))
{%- endif %}
group by date
order by date desc
