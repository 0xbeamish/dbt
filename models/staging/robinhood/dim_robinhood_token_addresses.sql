{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["token_address"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="ROBINHOOD",
    )
}}

WITH robinhood_deployed_tokens AS (
    SELECT DISTINCT to_address AS token_address
    FROM {{source("ARBITRUM_FLIPSIDE", "fact_traces")}}
    WHERE type = 'CREATE2' AND origin_from_address = '0xcbdf630a858e7d87b5b08d92968ca14ca0f8f556'
)
SELECT
    rdt.token_address AS token_address
    , rt.token
    , rt.name
    , rt.category
FROM {{ref("robinhood_tokens")}} rt
RIGHT JOIN robinhood_deployed_tokens rdt ON LOWER(rdt.token_address) = LOWER(rt.address)
WHERE rt.token IS NOT NULL