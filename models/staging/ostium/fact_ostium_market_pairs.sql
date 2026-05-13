{{ config(materialized="table", snowflake_warehouse='OSTIUM') }}

/*
  Ostium market pairs registry.

  V1 (pre-2026-04-28): PairsStorage contract emitted PairAdded events with
    bytes32-encoded `from`/`to` strings (decoded via HEX_TO_UTF8).
    Address: 0x260e349f643f12797fdc6f8c9d3df211d5577823
    Source: https://ostium-labs.gitbook.io/ostium-docs/security/smart-contract-audits

  V2 (post-2026-04-28 contract upgrade): new storage contract emits
    PairAdded with regular string `from`/`to` (no bytes32 padding).
    Address: 0xff162c694eaa571f685030649814282ea457f169

  V1 and V2 use DIFFERENT pair_index → symbol mappings (e.g., V1 idx=5
  is XAU, V2 idx=5 is ADA), so consumers MUST filter on `pairs_version`
  when joining to trade events.
*/

WITH community_market_pairs_v1 AS (
    SELECT
        block_timestamp,
        decoded_log:index::NUMBER AS pair_index,
        HEX_TO_UTF8(decoded_log:from::STRING) AS from_symbol,
        HEX_TO_UTF8(decoded_log:to::STRING) AS to_symbol,
        HEX_TO_UTF8(decoded_log:from::STRING) || ' - ' || HEX_TO_UTF8(decoded_log:to::STRING) AS market_pair,
        'v1' AS pairs_version
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE
        contract_address = LOWER('0x260e349f643f12797fdc6f8c9d3df211d5577823')
        AND TOPIC_0 = LOWER('0x797331683c7d888af91e5c6800626a01b5f1f7337a712c6915baa1b39c138a09') --event_name = 'PairAdded'
        AND tx_succeeded
)

, community_market_pairs_v2 AS (
    SELECT
        block_timestamp,
        decoded_log:index::NUMBER AS pair_index,
        decoded_log:from::STRING AS from_symbol,
        decoded_log:to::STRING AS to_symbol,
        decoded_log:from::STRING || ' - ' || decoded_log:to::STRING AS market_pair,
        'v2' AS pairs_version
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE
        contract_address = LOWER('0xff162c694eaa571f685030649814282ea457f169')
        AND event_name = 'PairAdded'
        AND tx_succeeded
)

SELECT * FROM community_market_pairs_v1
UNION ALL
SELECT * FROM community_market_pairs_v2
