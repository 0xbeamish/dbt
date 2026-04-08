{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "symbol"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

{#
    xStocks on-chain transfer volume (wallet-to-wallet).
    Excludes mints (from zero) and burns (to zero/incinerator).
    This is the actual trading/transfer activity on-chain.
#}

WITH equity_prices AS (
    SELECT date, ticker, MAX(close) AS price
    FROM GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA
    GROUP BY date, ticker
)

, transfers AS (
    SELECT
        DATE(t.block_timestamp) AS date
        , xt.symbol
        , t.from_address
        , t.to_address
        , t.amount AS amount_native
    FROM {{ ref("fact_solana_token_transfers") }} t
    INNER JOIN {{ ref("xstocks_tokens") }} xt
        ON LOWER(t.contract_address) = LOWER(xt.address)
    WHERE t.from_address != '1nc1nerator11111111111111111111111111111111'
      AND t.to_address != '1nc1nerator11111111111111111111111111111111'
      AND t.from_address != '11111111111111111111111111111111'
      AND t.to_address != '11111111111111111111111111111111'
      AND t.amount > 0
      {% if is_incremental() %}
          AND t.block_timestamp >= DATEADD('day', -3, (SELECT MAX(date) FROM {{ this }}))
      {% else %}
          AND t.block_timestamp >= '2025-06-01'
      {% endif %}
)

, daily_volume AS (
    SELECT
        date
        , symbol
        , SUM(amount_native) AS transfer_volume_native
        , COUNT(*) AS num_transfers
        , COUNT(DISTINCT from_address) AS unique_senders
        , COUNT(DISTINCT to_address) AS unique_receivers
    FROM transfers
    GROUP BY 1, 2
)

, with_price AS (
    SELECT
        dv.date
        , dv.symbol
        , dv.transfer_volume_native
        , dv.num_transfers
        , dv.unique_senders
        , dv.unique_receivers
        , COALESCE(
            ep.price
            , LAG(ep.price) IGNORE NULLS OVER (PARTITION BY dv.symbol ORDER BY dv.date)
        ) AS price
    FROM daily_volume dv
    LEFT JOIN equity_prices ep
        ON dv.date = ep.date
        AND LEFT(dv.symbol, LENGTH(dv.symbol) - 1) = ep.ticker
)

SELECT
    date
    , symbol
    , price
    , transfer_volume_native
    , ROUND(transfer_volume_native * price, 2) AS transfer_volume_usd
    , num_transfers
    , unique_senders
    , unique_receivers
FROM with_price
WHERE price IS NOT NULL
