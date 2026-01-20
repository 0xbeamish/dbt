{{ config(
    materialized="table",
    snowflake_warehouse="TRON_TVL_SM"
) }}

WITH raw_v1_data AS (
    SELECT
        SOURCE_JSON,
        EXTRACTION_DATE,
        SOURCE_URL
    FROM {{ source("PROD_LANDING", "RAW_SUNSWAP_V1_TVL") }}
    {% if is_incremental() %}
    WHERE EXTRACTION_DATE >= (
        SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }} WHERE version = 'v1'
    )
    {% endif %}
),

raw_v2_data AS (
    SELECT
        SOURCE_JSON,
        EXTRACTION_DATE,
        SOURCE_URL
    FROM {{ source("PROD_LANDING", "RAW_SUNSWAP_V2_TVL") }}
    {% if is_incremental() %}
    WHERE EXTRACTION_DATE >= (
        SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }} WHERE version = 'v2'
    )
    {% endif %}
),

-- Flatten V1 time-series array
flattened_v1 AS (
    SELECT
        f.value:time::number / 1000 AS timestamp_unix,  -- V1 uses milliseconds, convert to seconds
        f.value:liquidity::float AS tvl_usd,
        r.EXTRACTION_DATE,
        'v1' AS version
    FROM raw_v1_data r,
    LATERAL FLATTEN(input => r.SOURCE_JSON:data) f
),

-- Flatten V2 time-series array
flattened_v2 AS (
    SELECT
        f.value:time::number AS timestamp_unix,
        f.value:liquidity::float AS tvl_usd,
        r.EXTRACTION_DATE,
        'v2' AS version
    FROM raw_v2_data r,
    LATERAL FLATTEN(input => r.SOURCE_JSON:data) f
),

-- V3 data from on-chain balance tracking
v3_tvl AS (
    SELECT
        date,
        sum(balance) as tvl_usd,
        'v3' AS version,
        'tron' AS chain,
        'sunswap-v3' AS protocol
    FROM {{ ref("fact_sun_v3_tvl") }}
    {% if is_incremental() %}
    WHERE date >= (
        SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }} WHERE version = 'v3'
    )
    {% endif %}
    GROUP BY 1
),

-- Convert V1/V2 flattened format to match V3 structure
v1_v2_converted AS (
    SELECT
        TO_DATE(TO_TIMESTAMP(timestamp_unix)) AS date,
        tvl_usd,
        version,
        'tron' AS chain,
        'sunswap-' || version AS protocol,
        EXTRACTION_DATE
    FROM (
        SELECT * FROM flattened_v1
        UNION ALL
        SELECT * FROM flattened_v2
    )
    WHERE tvl_usd > 0  -- Filter out invalid data
),

-- Deduplicate V1/V2 data
v1_v2_deduped AS (
    SELECT
        date,
        tvl_usd,
        version,
        chain,
        protocol,
        EXTRACTION_DATE,
        ROW_NUMBER() OVER (
            PARTITION BY date, version
            ORDER BY EXTRACTION_DATE DESC
        ) AS rn
    FROM v1_v2_converted
),

-- Union all versions
all_versions AS (
    SELECT
        date,
        tvl_usd,
        version,
        chain,
        protocol
    FROM v1_v2_deduped
    WHERE rn = 1

    UNION ALL

    SELECT
        date,
        tvl_usd,
        version,
        chain,
        protocol
    FROM v3_tvl
)

SELECT
    date,
    tvl_usd,
    version,
    chain,
    protocol
FROM all_versions
{% if is_incremental() %}
WHERE date >= (SELECT DATEADD('day', -3, MIN(date)) FROM (
    SELECT MAX(date) AS date FROM {{ this }} WHERE version = 'v1'
    UNION ALL
    SELECT MAX(date) AS date FROM {{ this }} WHERE version = 'v2'
    UNION ALL
    SELECT MAX(date) AS date FROM {{ this }} WHERE version = 'v3'
))
{% endif %}
ORDER BY date DESC, version
