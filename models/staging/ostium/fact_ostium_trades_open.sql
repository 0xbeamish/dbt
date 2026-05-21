{{
  config(
    materialized="incremental",
    snowflake_warehouse='OSTIUM',
    unique_key=['tx_hash', 'trade_id', 'pairs_version'],
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
  )
}}

/*
  Ostium trade opens fact.

  INCREMENTAL: merges on (tx_hash, trade_id, pairs_version) with a 2-day
  lookback window on the main open-event scans. Periodic --full-refresh
  is recommended to pick up late collateral_delta updates (TopUp/
  RemoveCollateralExecuted can fire weeks after the open and won't
  re-merge an old open row in incremental mode).

  V1 (pre-2026-04-28): trading contract 0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9
    emitted MarketOpenExecuted / LimitOpenExecuted events with a flat
    payload. Collateral /1e6 (USDC, hardcoded), leverage /1e2, openPrice /1e18.

  V2 (post-2026-04-28): storage contract 0xff162c694eaa571f685030649814282ea457f169
    emits a single MarketExecuted event with `open: true|false` discriminator,
    nested `t` struct, and `collateralPriceUsd` for USD-denominated notional
    on non-USDC collaterals. Collateral decimals depend on collateralIndex:
      - idx=2: 18-dec (ETH, ~$2300)
      - idx=3: 6-dec  (USDC, ~$1) — 96% of V2 fills
      - idx=4: 18-dec (mystery $0.55 collateral — likely ARB)
    Leverage scale changed to /1e3 (V1 was /1e2). OpenPrice scale changed
    to /1e10 (V1 was /1e18).

  `pairs_version` discriminates which entry in fact_ostium_market_pairs to
  join against — V1 and V2 pair_index values are NOT compatible
  (V1 idx=5 = XAU; V2 idx=5 = ADA).
*/

WITH opening_fees AS (
    -- Fees emit on BOTH V1 and V2 trading contracts; UNION both sources.
    -- TRY_TO_NUMBER on amount because uint256 sentinel values occasionally show
    -- up in fee event data and would overflow Snowflake's NUMBER(38).
    SELECT
        decoded_log:tradeId AS trade_id,
        COALESCE(MAX(CASE WHEN event_name = 'DevFeeCharged' THEN TRY_TO_NUMBER(decoded_log:amount::string) / 1e6 ELSE 0 END), 0) AS dev_fee,
        COALESCE(MAX(CASE WHEN event_name = 'VaultOpeningFeeCharged' THEN TRY_TO_NUMBER(decoded_log:amount::string) / 1e6 ELSE 0 END), 0) AS vault_open_fee,
        COALESCE(MAX(CASE WHEN event_name = 'OracleFeeCharged' THEN TRY_TO_NUMBER(decoded_log:amount::string) / 1e6 ELSE 0 END), 0) AS oracle_fee
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE
        contract_address IN (
            LOWER('0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9'), -- V1 trading
            LOWER('0xff162c694eaa571f685030649814282ea457f169')  -- V2 storage
        )
        AND event_name IN ('DevFeeCharged', 'VaultOpeningFeeCharged', 'OracleFeeCharged')
        AND tx_succeeded
        AND block_timestamp >= '2024-08-01' -- Ostium V1 launch; partition prune
        {% if is_incremental() %}
        -- Fees are emitted in the same tx as the open event, so the lookback
        -- window is the same. Safe to filter here.
        AND block_timestamp >= (SELECT DATEADD('day', -2, MAX(block_timestamp)) FROM {{ this }})
        {% endif %}
    GROUP BY 1
)

, async_collat_actions AS (
    WITH base AS (
        SELECT
            block_timestamp,
            tx_hash,
            'TopUpCollateralExecuted' AS event_name,
            TO_NUMERIC(decoded_log:tradeId) AS trade_id,
            TO_NUMERIC(decoded_log:pairIndex) AS pair_index,
            decoded_log:topUpAmount / 1e6 AS collateral,
            decoded_log:newLeverage / 1e2 AS leverage,
            NULL AS tp,
            NULL AS sl
        FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        WHERE
            event_name = 'TopUpCollateralExecuted'
            AND contract_address = LOWER('0x6d0ba1f9996dbd8885827e1b2e8f6593e7702411')
            AND tx_succeeded
            AND block_timestamp >= '2024-08-01' -- Ostium V1 launch; partition prune

        UNION ALL

        SELECT
            block_timestamp,
            tx_hash,
            'RemoveCollateralExecuted' AS event_name,
            -- TRY_TO_NUMERIC + ::string: HEX_TO_INT can return uint256 values
            -- (e.g., MAX_UINT256 sentinel for "no SL/TP") that overflow NUMBER(38).
            -- TRY_ variant returns NULL for those rows instead of failing the build.
            TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(TOPIC_2)::string) AS trade_id,
            TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[0])::string) AS pair_index,
            TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[1])::string) / 1e6 AS collateral,
            TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[2])::string) / 1e2 AS leverage,
            TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[3])::string) / 1e18 AS tp,
            TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[4])::string) / 1e18 AS sl
        FROM (
            SELECT
                block_timestamp,
                tx_hash,
                TOPIC_2,
                REGEXP_SUBSTR_ALL(SUBSTR(data, 3), '.{64}') AS segmented_data
            FROM {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
            WHERE
                contract_address = LOWER('0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9')
                AND TOPIC_0 = LOWER('0xd182bace90998b7a07a54165b7beb87743756042148ff3dceb8181dd446533f4')
                AND tx_succeeded
                AND block_timestamp >= '2024-08-01' -- Ostium V1 launch; partition prune
        )
    )
    SELECT
        b.trade_id,
        SUM(CASE WHEN event_name = 'TopUpCollateralExecuted' THEN b.collateral ELSE b.collateral * -1 END) AS collateral_delta,
        MAX(l.leverage) AS latest_leverage,
        MAX(l.tp) AS latest_tp,
        MAX(l.sl) AS latest_sl,
        MAX(l.tx_hash) AS sample1
    FROM base b
    LEFT JOIN (
        SELECT
            trade_id,
            tx_hash,
            leverage,
            tp,
            sl,
            ROW_NUMBER() OVER (PARTITION BY trade_id ORDER BY block_timestamp DESC) AS rank
        FROM base
        QUALIFY rank = 1
    ) l ON b.trade_id = l.trade_id
    GROUP BY 1
)

, market_pairs_v1 AS (
    SELECT pair_index, market_pair
    FROM {{ ref('fact_ostium_market_pairs') }}
    WHERE pairs_version = 'v1'
    QUALIFY ROW_NUMBER() OVER (PARTITION BY pair_index ORDER BY block_timestamp DESC) = 1
)

, market_pairs_v2 AS (
    SELECT pair_index, market_pair
    FROM {{ ref('fact_ostium_market_pairs') }}
    WHERE pairs_version = 'v2'
    QUALIFY ROW_NUMBER() OVER (PARTITION BY pair_index ORDER BY block_timestamp DESC) = 1
)

, trade_opens_v1 AS (
    -- TRY_TO_NUMBER on every numeric cast — V1 event JSON occasionally carries
    -- uint256 values that overflow Snowflake's NUMBER(38). Bad rows yield NULL
    -- instead of failing the whole table build. (One row in V1 history has a
    -- 49-digit value somewhere — root cause investigated separately.)
    SELECT
        l.block_timestamp,
        l.tx_hash,
        decoded_log:"t":index AS trade_index,
        'open' AS trade_type,
        CASE WHEN event_name = 'LimitOpenExecuted' THEN 'limit' ELSE 'market' END AS order_type,
        decoded_log:"orderId"::string AS trade_id,
        decoded_log:"t":"pairIndex" AS pair_index,
        mp.market_pair,
        CASE WHEN decoded_log:"t":buy = TRUE THEN 'buy / long' ELSE 'sell / short' END AS side,
        TRY_TO_NUMBER(decoded_log:"t":collateral::string) / 1e6 AS collateral,
        TRY_TO_NUMBER(decoded_log:"t":leverage::string) / 1e2 AS leverage,
        TRY_TO_NUMBER(decoded_log:"t":"openPrice"::string) / 1e18 AS open_price,
        TRY_TO_NUMBER(decoded_log:"t":sl::string) / 1e18 AS stop_loss,
        TRY_TO_NUMBER(decoded_log:"t":tp::string) / 1e18 AS take_profit,
        decoded_log:"t":trader AS trader,
        decoded_log:tradeNotional AS notional_raw,
        (TRY_TO_NUMBER(decoded_log:"t":collateral::string) / 1e6)
            * (TRY_TO_NUMBER(decoded_log:"t":leverage::string) / 1e2) AS volume,
        TRY_TO_NUMBER(decoded_log:priceImpactP::string) / 1e18 AS price_impact_percent,
        f.dev_fee,
        f.oracle_fee,
        f.vault_open_fee,
        a.collateral_delta,
        a.latest_leverage,
        a.latest_tp,
        a.latest_sl,
        'v1' AS pairs_version
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }} l
        LEFT JOIN market_pairs_v1 mp ON l.decoded_log:"t":"pairIndex" = mp.pair_index
        LEFT JOIN opening_fees f ON l.decoded_log:"orderId" = f.trade_id
        LEFT JOIN async_collat_actions a ON l.decoded_log:"orderId" = a.trade_id
    WHERE
        contract_address = LOWER('0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9')
        AND TOPIC_0 IN (
            LOWER('0x19c8a7be769082e3461a241a3b6af0adad9302b7c1623ab8adb4d787fd9df67c'), -- LimitOpenExecuted
            LOWER('0xf14b61759b2364f919bb1ce7c68a72e7c012733a5225c194c4f9e8460d9bc0ee')  -- MarketOpenExecuted
        )
        AND tx_succeeded
        AND block_timestamp >= '2024-08-01' -- Ostium V1 launched 2024-08-27; partition prune
        {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -2, MAX(block_timestamp)) FROM {{ this }})
        {% endif %}
)

, trade_opens_v2 AS (
    -- V2 opens via MarketExecuted (open=true). Fees / collat_delta JOINs deferred.
    --
    -- TODO(v2-fees): the V2 fee event surface is split across THREE contracts and
    -- uses a DIFFERENT trade_id space than MarketExecuted.t.index. See followup.
    --
    -- TRY_TO_NUMBER on every numeric cast — V2 event JSON can carry uint256
    -- values that overflow Snowflake's NUMBER(38). Bad rows yield NULL instead
    -- of failing the whole table build.
    SELECT
        l.block_timestamp,
        l.tx_hash,
        decoded_log:"t":index AS trade_index,
        'open' AS trade_type,
        CASE WHEN TRY_TO_NUMBER(decoded_log:"t":"tradeType"::string) = 1
             THEN 'limit' ELSE 'market' END AS order_type,
        -- V2 trade identifier: (t.user, t.pairIndex, t.index) composite.
        -- t.index alone is NOT unique — it's a per-(user, pair) counter, so
        -- t.index=0 appears 11K+ times across different trades. Verified empirically:
        --   WITHIN opens-only: composite is unique 1:1 (7-day sample)
        --   ACROSS opens+closes: composite repeats once per trade (open + close share it)
        -- This composite is what links V2 open events to their close events.
        decoded_log:"t":"user"::string || ':' ||
            decoded_log:"t":"pairIndex"::string || ':' ||
            decoded_log:"t":index::string AS trade_id,
        decoded_log:"t":"pairIndex" AS pair_index,
        mp.market_pair,
        CASE WHEN decoded_log:"t":long = TRUE THEN 'buy / long' ELSE 'sell / short' END AS side,
        CASE
            WHEN TRY_TO_NUMBER(decoded_log:"t":"collateralIndex"::string) = 3
                THEN TRY_TO_NUMBER(decoded_log:"t":"collateralAmount"::string) / 1e6
            ELSE TRY_TO_NUMBER(decoded_log:"t":"collateralAmount"::string) / 1e18
        END AS collateral,
        TRY_TO_NUMBER(decoded_log:"t":"leverage"::string) / 1e3 AS leverage,
        TRY_TO_NUMBER(decoded_log:"t":"openPrice"::string) / 1e10 AS open_price,
        TRY_TO_NUMBER(decoded_log:"t":sl::string) / 1e10 AS stop_loss,
        TRY_TO_NUMBER(decoded_log:"t":tp::string) / 1e10 AS take_profit,
        decoded_log:"t":"user" AS trader,
        decoded_log:"priceImpact":"positionSizeToken" AS notional_raw,
        CASE
            WHEN TRY_TO_NUMBER(decoded_log:"t":"collateralIndex"::string) = 3
                THEN (TRY_TO_NUMBER(decoded_log:"t":"collateralAmount"::string) / 1e6)
            ELSE (TRY_TO_NUMBER(decoded_log:"t":"collateralAmount"::string) / 1e18)
        END * (TRY_TO_NUMBER(decoded_log:"t":"leverage"::string) / 1e3)
          * (TRY_TO_NUMBER(decoded_log:"collateralPriceUsd"::string) / 1e8) AS volume,
        TRY_TO_NUMBER(decoded_log:"priceImpact":"totalPriceImpactP"::string) / 1e10 AS price_impact_percent,
        NULL AS dev_fee,
        NULL AS oracle_fee,
        NULL AS vault_open_fee,
        NULL AS collateral_delta,
        NULL AS latest_leverage,
        NULL AS latest_tp,
        NULL AS latest_sl,
        'v2' AS pairs_version
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }} l
        LEFT JOIN market_pairs_v2 mp ON l.decoded_log:"t":"pairIndex" = mp.pair_index
    WHERE
        contract_address = LOWER('0xff162c694eaa571f685030649814282ea457f169')
        AND event_name = 'MarketExecuted'
        AND decoded_log:"open"::boolean = TRUE
        AND tx_succeeded
        AND block_timestamp >= '2026-04-28' -- V2 launched 2026-04-28; partition prune
        {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -2, MAX(block_timestamp)) FROM {{ this }})
        {% endif %}
)

SELECT
    block_timestamp,
    tx_hash,
    trade_index,
    trade_type,
    order_type,
    trade_id,
    pair_index,
    market_pair,
    side,
    collateral,
    leverage,
    open_price,
    stop_loss,
    take_profit,
    trader,
    notional_raw,
    volume,
    price_impact_percent,
    dev_fee,
    oracle_fee,
    vault_open_fee,
    collateral_delta,
    latest_leverage,
    latest_tp,
    latest_sl,
    pairs_version
FROM trade_opens_v1
UNION ALL
SELECT
    block_timestamp,
    tx_hash,
    trade_index,
    trade_type,
    order_type,
    trade_id,
    pair_index,
    market_pair,
    side,
    collateral,
    leverage,
    open_price,
    stop_loss,
    take_profit,
    trader,
    notional_raw,
    volume,
    price_impact_percent,
    dev_fee,
    oracle_fee,
    vault_open_fee,
    collateral_delta,
    latest_leverage,
    latest_tp,
    latest_sl,
    pairs_version
FROM trade_opens_v2
