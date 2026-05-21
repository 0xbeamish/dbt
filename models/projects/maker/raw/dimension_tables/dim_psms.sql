{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT DISTINCT
    u as psm_address,
    ilk
FROM {{ ref('fact_vat_frob') }}
WHERE ilk LIKE 'PSM-%'