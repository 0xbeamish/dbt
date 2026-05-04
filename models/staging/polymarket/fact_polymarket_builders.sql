{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET"
    )
}}

WITH raw AS (
    SELECT
        TRY_TO_DATE(SNAPSHOT_DATE) AS date,
        UPPER(TIME_PERIOD) AS time_period,
        TRY_TO_NUMBER(RANK) AS rank,
        BUILDER AS builder,
        TRY_TO_DOUBLE(VOLUME) AS volume,
        TRY_TO_NUMBER(ACTIVE_USERS) AS active_users,
        TO_BOOLEAN(VERIFIED) AS verified,
        BUILDER_LOGO AS builder_logo,
        EXTRACTION_TIMESTAMP
    FROM {{ source("PROD_LANDING", "raw_polymarket_builders") }}
    WHERE SNAPSHOT_DATE IS NOT NULL
      AND BUILDER IS NOT NULL
)

SELECT
    date,
    time_period,
    rank,
    builder,
    volume,
    active_users,
    verified,
    builder_logo
FROM raw
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY date, time_period, builder
    ORDER BY EXTRACTION_TIMESTAMP DESC
) = 1
