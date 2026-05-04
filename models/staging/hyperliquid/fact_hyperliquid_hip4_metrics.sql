{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

-- HIP-4 outcome markets (recurring binary outcomes).
-- Per https://hyperliquid.gitbook.io/hyperliquid-docs/for-developers/api/asset-ids,
-- HIP-4 outcome asset IDs sit in the >= 100,000,000 range:
--     asset_id = 100_000_000 + encoding,  where encoding = 10 * outcome_id + side
-- and surface in fills as `#N` (spot-coin notation) or `+N` (token-name notation),
-- where N is the encoding. Per the spec, `side` is binary: 0 = YES (settles
-- in-the-money if mark >= target), 1 = NO. Encodings whose `side` is anything
-- other than 0 or 1 are malformed and excluded.
-- The regex `^[#+][0-9]+$` enforces the prefix+digits format end-to-end so that
-- any spot token whose name happens to start with `#` or `+` but is not a valid
-- HIP-4 encoding (e.g. would-be `+ABC`) is excluded.
-- Underlying (BTC, ETH, etc.) is encoded only in the off-chain outcome spec, not
-- in the on-chain `coin` field. Until an outcome-meta lookup lands, we expose
-- markets at the outcome_id level without underlying labeling.
WITH base_trades AS (
    SELECT
        trade_timestamp::date AS date
        , transaction_hash
        , from_address
        , fee
        , price
        , size
        , base_asset
        , TRY_TO_NUMBER(SUBSTR(base_asset, 2)) AS encoded_id
        , FLOOR(TRY_TO_NUMBER(SUBSTR(base_asset, 2)) / 10)::INT AS outcome_id
        , (TRY_TO_NUMBER(SUBSTR(base_asset, 2)) % 10)::INT AS side
        , 100000000 + TRY_TO_NUMBER(SUBSTR(base_asset, 2)) AS asset_id
    FROM {{ ref('fact_hyperliquid_spot_trades') }}
    WHERE REGEXP_LIKE(base_asset, '^[#+][0-9]+$')
      AND TRY_TO_NUMBER(SUBSTR(base_asset, 2)) IS NOT NULL
      AND 100000000 + TRY_TO_NUMBER(SUBSTR(base_asset, 2)) >= 100000000
      -- Binary outcome: side must be 0 (YES) or 1 (NO) per HIP-4 spec.
      AND (TRY_TO_NUMBER(SUBSTR(base_asset, 2)) % 10) IN (0, 1)
)

, dau_total AS (
    SELECT
        date
        , COUNT(DISTINCT from_address) AS spot_dau
    FROM base_trades
    GROUP BY 1
)

, metrics_by_market AS (
    SELECT
        date
        , asset_id
        , outcome_id
        , side
        , COUNT(DISTINCT transaction_hash) AS spot_txns
        , SUM(fee) AS spot_fees
        -- Notional volume in shares (contracts). Each binary outcome share settles
        -- to $1, so share count equals max settlement value.
        -- Divide by 2 because both sides (buy + sell) of every match are recorded as separate fills.
        , SUM(size) / 2 AS spot_volume
    FROM base_trades
    GROUP BY 1, 2, 3, 4
)

SELECT
    m.date
    , m.asset_id
    , m.outcome_id
    , m.side
    , m.outcome_id::string || ':' || m.side::string AS market_key
    , m.spot_txns
    , m.spot_fees
    , m.spot_volume
    , dt.spot_dau
FROM metrics_by_market AS m
LEFT JOIN dau_total AS dt
    ON m.date = dt.date
