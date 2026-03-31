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
),

contract_metadata AS (
    SELECT
        LOWER(address) AS contract_address
        , symbol
        , TRIM(REGEXP_REPLACE(
            REGEXP_REPLACE(
                REGEXP_REPLACE(
                    REGEXP_REPLACE(
                        REGEXP_REPLACE(name, '\\s*(Common Stock|Common Shares|Common stock|Ordinary Shares?|Ordinary Share|Com Par).*$', ''),
                        '\\s*(Class [A-C]|Series [A-C]).*$', ''
                    ),
                    ',?\\s*(Inc\\.?|Ltd\\.?|Corp\\.?|Corporation|Limited|Public Limited Company|L\\.P\\.|N\\.V\\.|S\\.A\\.|PLC|plc|Co\\.)$', ''
                ),
                ',?\\s*(Inc\\.?|Ltd\\.?|Corp\\.?|Corporation|Limited)$', ''
            ),
            '^The\\s+', ''
        )) AS name
    FROM {{source("ARBITRUM_FLIPSIDE", "dim_contracts")}}
    WHERE LOWER(address) IN (SELECT LOWER(token_address) FROM robinhood_deployed_tokens)
    QUALIFY ROW_NUMBER() OVER (PARTITION BY LOWER(address) ORDER BY address) = 1
)

SELECT
    rdt.token_address AS token_address
    , COALESCE(NULLIF(rt.token, ''), NULLIF(cm.symbol, ''), CONCAT('UNKNOWN_0x', UPPER(SUBSTRING(rdt.token_address, 3, 8)))) AS token
    , COALESCE(NULLIF(rt.name, ''), NULLIF(TRIM(cm.name), ''), CONCAT('Unknown Token 0x', UPPER(SUBSTRING(rdt.token_address, 3, 8)))) AS name
    , COALESCE(NULLIF(rt.category, ''), 'Uncategorized') AS category
FROM robinhood_deployed_tokens rdt
LEFT JOIN {{ref("robinhood_tokens")}} rt ON LOWER(rdt.token_address) = LOWER(rt.address)
LEFT JOIN contract_metadata cm ON LOWER(rdt.token_address) = cm.contract_address