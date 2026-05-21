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
  Ostium trade closures fact.

  INCREMENTAL: merges on (tx_hash, trade_id, pairs_version) with a 2-day
  lookback. Closure fees (FeesCharged, VaultLiqFeeCharged) fire same-tx
  as the close event, so same lookback applies safely to closure_fees.

  V1 (pre-2026-04-28):
    - Decoded LimitCloseExecuted / MarketCloseExecuted from trading contract
      0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9
    - Raw MarketCloseExecutedV2 from same contract (still firing post-Apr 28
      for legacy V1 positions winding down).

  V2 (post-2026-04-28 contract upgrade):
    - MarketExecuted with `open: false` from storage contract
      0xff162c694eaa571f685030649814282ea457f169.

  `pairs_version` discriminator ensures downstream JOINs to opens link the
  right trade_id (V1 orderId space and V2 trade.index space can collide
  numerically).
*/

WITH closure_fees AS (
    SELECT
        decoded_log:tradeId AS trade_id,
        COALESCE(MAX(CASE WHEN event_name = 'FeesCharged' THEN decoded_log:rolloverFees / 1e6 ELSE 0 END), 0) AS rollover_fees,
        COALESCE(MAX(CASE WHEN event_name = 'FeesCharged' THEN decoded_log:fundingFees / 1e6 ELSE 0 END), 0) AS funding_fees,
        COALESCE(MAX(CASE WHEN event_name = 'VaultLiqFeeCharged' THEN decoded_log:amount / 1e6 ELSE 0 END), 0) AS vault_liq_fees
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE
        ((event_name = 'FeesCharged' AND contract_address = LOWER('0x3890243a8fc091c626ed26c087a028b46bc9d66c'))
         OR (event_name = 'VaultLiqFeeCharged' AND contract_address IN (
            LOWER('0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9'), -- V1 trading
            LOWER('0xff162c694eaa571f685030649814282ea457f169')  -- V2 storage
         )))
        AND tx_succeeded
        AND block_timestamp >= '2024-08-01' -- Ostium V1 launch; partition prune
        {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -2, MAX(block_timestamp)) FROM {{ this }})
        {% endif %}
    GROUP BY 1
)

, trade_closures_v1 AS (
    SELECT
        l.block_timestamp,
        l.tx_hash,
        'close' AS trade_type,
        CASE
            WHEN event_name = 'MarketCloseExecuted' THEN 'market'
            WHEN decoded_log:orderType = 0 THEN 'tp'
            WHEN decoded_log:orderType = 1 THEN 'sl'
            WHEN decoded_log:orderType = 2 THEN 'liq'
            WHEN decoded_log:orderType = 3 THEN 'limit'
            ELSE NULL
        END AS order_type,
        -- V1 close-side trade_id: cast to ::string for V1/V2 UNION type
        -- consistency. Previously TRY_TO_NUMERIC; the behavior change is that
        -- a malformed tradeId now flows through as a string (and would simply
        -- fail to back-join to an open) instead of being NULL-dropped. Low
        -- risk in practice — tradeId is a numeric event field by contract.
        decoded_log:"tradeId"::string AS trade_id,
        TRY_TO_NUMERIC(decoded_log:percentProfit::string) / 1e6 AS profit_percent,
        TRY_TO_NUMERIC(decoded_log:price::string) / 1e18 AS close_price,
        TRY_TO_NUMERIC(decoded_log:priceImpactP::string) / 1e18 AS closing_price_impact_perc,
        TRY_TO_NUMERIC(decoded_log:usdcSentToTrader::string) / 1e6 AS usdc_sent,
        TRY_TO_NUMERIC(decoded_log:orderId::string) AS order_id,
        f.rollover_fees,
        f.funding_fees,
        f.vault_liq_fees,
        'v1' AS pairs_version
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }} l
        LEFT JOIN closure_fees f ON l.decoded_log:"tradeId" = f.trade_id
    WHERE
        contract_address = LOWER('0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9')
        AND TOPIC_0 IN (
            LOWER('0x6d2428396742e21de629bc9398950301d56c1aa493d8de859c4ee751aa02a9b6'), -- LimitCloseExecuted
            LOWER('0x5a988d8359c57f866538ea68df714da9c916a4903309f854821b8a8cb3f376e1')  -- MarketCloseExecuted
        )
        AND tx_succeeded
        AND block_timestamp >= '2024-08-01' -- Ostium V1 launch; partition prune
        {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -2, MAX(block_timestamp)) FROM {{ this }})
        {% endif %}
)

, trade_closures_v1_raw AS (
    -- MarketCloseExecutedV2 from raw logs (V1 contract, still firing for legacy positions)
    SELECT
        block_timestamp,
        tx_hash,
        'close' AS trade_type,
        'market' AS order_type,
        -- See note on the prior block. HEX_TO_INT returns a numeric string from
        -- a uint256 hex topic; ::string is a no-op shape cast for UNION typing.
        PC_DBT_DB.PROD.HEX_TO_INT(TOPIC_2)::string AS trade_id,
        TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT_WITH_ENCODING('s2c', segmented_data[2])::string) / 1e6 AS profit_percent,
        TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[0])::string) / 1e18 AS close_price,
        TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[1])::string) / 1e18 AS closing_price_impact_perc,
        TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(segmented_data[3])::string) / 1e6 AS usdc_sent,
        TRY_TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(TOPIC_1)::string) AS order_id,
        rollover_fees,
        funding_fees,
        vault_liq_fees,
        'v1' AS pairs_version
    FROM (
        SELECT
            block_timestamp,
            tx_hash,
            TOPIC_1,
            TOPIC_2,
            REGEXP_SUBSTR_ALL(SUBSTR(data, 3), '.{64}') AS segmented_data,
            f.rollover_fees,
            f.funding_fees,
            f.vault_liq_fees
        FROM {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }} l
            LEFT JOIN closure_fees f ON TO_NUMERIC(PC_DBT_DB.PROD.HEX_TO_INT(TOPIC_2)) = f.trade_id
        WHERE
            contract_address = LOWER('0x7720fc8c8680bf4a1af99d44c6c265a74e9742a9')
            AND TOPIC_0 = LOWER('0xcaa9acf31fbbd991f267d1fe36d806a81db477c3ad5df64ed81b5155b960e8da')
            AND tx_succeeded
            AND block_timestamp >= '2024-08-01' -- Ostium V1 launch; partition prune
            {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -2, MAX(block_timestamp)) FROM {{ this }})
            {% endif %}
    )
)

, trade_closures_v2 AS (
    -- V2 closes: MarketExecuted with open=false on storage contract.
    SELECT
        l.block_timestamp,
        l.tx_hash,
        'close' AS trade_type,
        CASE WHEN decoded_log:"t":"tradeType"::number = 1 THEN 'limit' ELSE 'market' END AS order_type,
        -- V2 trade identifier: same composite as the open side
        -- (t.user, t.pairIndex, t.index) — so close events back-link to their
        -- open by trade_id alone. See fact_ostium_trades_open for the rationale.
        decoded_log:"t":"user"::string || ':' ||
            decoded_log:"t":"pairIndex"::string || ':' ||
            decoded_log:"t":index::string AS trade_id,
        decoded_log:"percentProfit"::number / 1e10 AS profit_percent,
        decoded_log:"marketPrice"::number / 1e10 AS close_price,
        decoded_log:"priceImpact":"totalPriceImpactP"::number / 1e10 AS closing_price_impact_perc,
        decoded_log:"amountSentToTrader"::number / 1e6 AS usdc_sent,
        NULL AS order_id,
        f.rollover_fees,
        f.funding_fees,
        f.vault_liq_fees,
        'v2' AS pairs_version
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }} l
        LEFT JOIN closure_fees f ON l.decoded_log:"t":index::string = f.trade_id::string
    WHERE
        contract_address = LOWER('0xff162c694eaa571f685030649814282ea457f169')
        AND event_name = 'MarketExecuted'
        AND decoded_log:"open"::boolean = FALSE
        AND tx_succeeded
        AND block_timestamp >= '2026-04-28' -- V2 launched 2026-04-28; partition prune
        {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -2, MAX(block_timestamp)) FROM {{ this }})
        {% endif %}
)

SELECT * FROM trade_closures_v1
UNION ALL
SELECT * FROM trade_closures_v1_raw
UNION ALL
SELECT * FROM trade_closures_v2
