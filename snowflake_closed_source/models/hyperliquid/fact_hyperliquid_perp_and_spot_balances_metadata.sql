{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["timestamp"],
    )
}}
SELECT 
    DATE(json_raw:timestamp::TIMESTAMP_NTZ(6)) AS date,
    json_raw:timestamp::TIMESTAMP_NTZ(6) AS timestamp,
    json_raw:failed_responses::BIGINT AS failed_responses,
    json_raw:successful_perp_responses::BIGINT AS successful_perp_responses,
    json_raw:successful_responses::BIGINT AS successful_responses,
    json_raw:successful_spot_responses::BIGINT AS successful_spot_responses,
    json_raw:total_addresses::BIGINT AS total_addresses,
    json_raw:workers_used::BIGINT AS workers_used,
    _load_timestamp_utc
FROM {{ source("SNOWPIPE_DB", "FACT_HYPERLIQUID_ASXN_PERP_AND_SPOT_BALANCES_HOURLY") }}
WHERE
    ARRAY_CONTAINS('_metadata'::VARIANT, OBJECT_KEYS(json_raw))
    {% if is_incremental() %}
    AND _load_timestamp_utc > (SELECT max(_load_timestamp_utc) FROM {{ this }})
    {% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY timestamp ORDER BY _load_timestamp_utc DESC) = 1