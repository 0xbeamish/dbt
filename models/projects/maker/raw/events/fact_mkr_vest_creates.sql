{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT
    block_timestamp AS ts,
    tx_hash AS hash,
    output_id,
    _bgn,
    _tau,
    _tot::number / 1e18 AS total_mkr
FROM {{ ref('fact_dssvesttransferrable_create') }}