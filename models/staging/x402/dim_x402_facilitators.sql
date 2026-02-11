{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

WITH latest_snapshot AS (
    SELECT
        LOWER(name) AS facilitator_name
        , LOWER(network) AS chain
        , LOWER(address) AS facilitator_address
    FROM {{ source('DLT_LANDING', 'raw_x402_facilitators') }}
    WHERE _dlt_load_id = (SELECT MAX(_dlt_load_id) FROM {{ source('DLT_LANDING', 'raw_x402_facilitators') }})
)
, watch_facilitators AS (
    SELECT
        CASE
            WHEN LOWER(name) ILIKE '%polygon%' THEN 'polygon labs'
            ELSE LOWER(name)
        END AS facilitator_name
        , LOWER(network) AS chain
        , LOWER(address) AS facilitator_address
    FROM {{ source('DLT_LANDING_WATCH_FACILITATORS', 'raw_x402_watch_facilitators') }}
    WHERE _dlt_load_id = (SELECT MAX(_dlt_load_id) FROM {{ source('DLT_LANDING_WATCH_FACILITATORS', 'raw_x402_watch_facilitators') }})
)
, unlabeled_facilitators AS (
    -- Manually identified facilitators without official labels
    -- Note: first_txn_date is kept in seed file only (for determining backfill_date var)
    SELECT
        'other' AS facilitator_name
        , LOWER(chain) AS chain
        , LOWER(facilitator_address) AS facilitator_address
    FROM {{ ref('dim_x402_unlabeled_facilitators') }}
)
,
-- Manual facilitators from seed file (sourced from https://dune.com/queries/6008146/9680789 and Polygon technical team)
manual_facilitators AS (
    SELECT
        LOWER(facilitator_name) AS facilitator_name
        , LOWER(chain) AS chain
        , LOWER(facilitator_address) AS facilitator_address
    FROM {{ ref('dim_x402_manual_facilitators') }}
)
SELECT
    facilitator_name
    , chain
    , facilitator_address
    , source_priority
FROM (
    SELECT
        facilitator_name
        , chain
        , facilitator_address
        , 'x402scan repo' AS source_priority
    FROM latest_snapshot

    UNION ALL

    SELECT
        facilitator_name
        , chain
        , facilitator_address
        , 'x402.watch' AS source_priority
    FROM watch_facilitators

    UNION ALL

    SELECT
        facilitator_name
        , chain
        , facilitator_address
        , 'manual' AS source_priority
    FROM manual_facilitators

    UNION ALL

    SELECT
        facilitator_name
        , chain
        , facilitator_address
        , 'unlabeled' AS source_priority
    FROM unlabeled_facilitators
) combined
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY chain, facilitator_address
    ORDER BY CASE source_priority
        WHEN 'x402scan repo' THEN 0
        WHEN 'x402.watch' THEN 1
        WHEN 'manual' THEN 2
        WHEN 'unlabeled' THEN 3
        ELSE 4
    END
) = 1

