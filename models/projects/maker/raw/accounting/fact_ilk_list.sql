{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT DISTINCT ilk
FROM (
    SELECT ilk
    FROM {{ ref('fact_vat_frob') }}

    UNION

    SELECT ilk
    FROM {{ ref('fact_spot_file') }}

    UNION

    SELECT ilk
    FROM {{ ref('fact_jug_file') }}
)