{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT
    transaction_hash AS hash,
    1 AS vested
FROM {{ ref('fact_dssvesttransferrable_vest') }}