{{
    config(
        materialized="table",
        snowflake_warehouse="X402",
        cluster_by=["server_wallet"]
    )
}}

WITH x402_scan_servers AS (
    SELECT 
        server_wallet
        , description
        , url
    FROM {{ source('DLT_LANDING_SERVER_LABELS', 'raw_server_labels') }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY server_wallet ORDER BY snapshot_timestamp DESC, description DESC NULLS LAST) = 1
)

, cb_bazaar_servers AS (
    SELECT 
        pay_to_address as server_wallet
        , description
        , resource_url as url
    FROM {{ source('DLT_LANDING_BAZAAR', 'raw_x402_bazaar') }}
    WHERE _dlt_load_id = (SELECT MAX(_dlt_load_id) FROM {{ source('DLT_LANDING_BAZAAR', 'raw_x402_bazaar') }})
    QUALIFY ROW_NUMBER() OVER (PARTITION BY pay_to_address ORDER BY description DESC NULLS LAST) = 1
)

SELECT
    COALESCE(x402.server_wallet, cb.server_wallet) as server_wallet
    , x402.description as x402_scan_description
    , x402.url as x402_scan_url
    , cb.description as cb_bazaar_description
    , cb.url as cb_bazaar_url
FROM x402_scan_servers x402
FULL OUTER JOIN cb_bazaar_servers cb
    ON LOWER(x402.server_wallet) = LOWER(cb.server_wallet)