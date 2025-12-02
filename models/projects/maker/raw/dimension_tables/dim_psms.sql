{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="dim_psms"
    )
}}

SELECT DISTINCT
    u as psm_address,
    ilk
FROM {{ ref('fact_vat_frob') }}
WHERE ilk LIKE 'PSM-%'