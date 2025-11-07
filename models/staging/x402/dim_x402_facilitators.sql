{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

WITH latest_snapshot AS (
    SELECT 
        LOWER(name) as facilitator_name
        , LOWER(network) as chain
        , address as facilitator_address
        , first_seen_timestamp
    FROM {{ source('DLT_LANDING', 'raw_x402_facilitators') }}
    WHERE _dlt_load_id = (SELECT MAX(_dlt_load_id) FROM {{ source('DLT_LANDING', 'raw_x402_facilitators') }})
)
SELECT 
    facilitator_name
    , chain
    , facilitator_address
    , first_seen_timestamp
FROM latest_snapshot

