{{
    config(
        materialized="incremental",
        incremental_strategy="delete+insert",
        unique_key=["date", "chain", "symbol"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

{#
    xStocks AUM matching Dune xStocks Official Dashboard methodology.
    Combines SVM (Solana) + EVM (Ethereum) with excluded addresses.
    Prices from GOLD.EQUITIES (underlying stock prices), not Flipside DEX prices.
    Symbol matching: strip trailing 'x' from xStock symbol to get equity ticker.

    Excluded addresses per Dune:
    - Solana: S7vYFFWH6BjJyEsdrPQpqpYTqLTrPRK6KW3VwsJuRaS (token owner)
    - Solana: HmMxmEjTbpGqgDsCCmgNfQKCbeH6QcGe1xKn9UXqXFqk (token owner)
    - Ethereum: 0x5f7a4c11bde4f218f0025ef444c369d838ffa2ad (Backed deployer)
#}

{# ── Equity prices (deduped, no forward-fill — handled at final output) ── #}
WITH equity_prices AS (
    SELECT date, ticker, MAX(close) AS price
    FROM GOLD.EQUITIES.GOLD_EQUITIES_PRICE_HISTORICAL_DATA
    GROUP BY date, ticker
)

{# ── SVM (Solana) ── #}
, svm_daily_supply AS (
    SELECT
        b.balance_date AS date
        , xt.symbol
        , 'solana' AS chain
        , SUM(b.amount) AS supply_native
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }} b
    INNER JOIN {{ ref("xstocks_tokens") }} xt
        ON b.mint = xt.address
    WHERE b.amount > 0
      AND b.owner NOT IN (
          'S7vYFFWH6BjJyEsdrPQpqpYTqLTrPRK6KW3VwsJuRaS',
          'HmMxmEjTbpGqgDsCCmgNfQKCbeH6QcGe1xKn9UXqXFqk'
      )
    {% if is_incremental() %}
      AND b.balance_date >= (SELECT DATEADD('day', -5, MAX(date)) FROM {{ this }} WHERE chain = 'solana')
    {% endif %}
    GROUP BY 1, 2
)

, svm_aum AS (
    SELECT
        s.date
        , s.chain
        , s.symbol
        , p.price
        , s.supply_native
    FROM svm_daily_supply s
    LEFT JOIN equity_prices p
        ON s.date = p.date
        AND LEFT(s.symbol, LENGTH(s.symbol) - 1) = p.ticker
)

{# ── EVM (Ethereum) — mint/burn supply minus deployer holdings ── #}
, evm_mint_burns AS (
    SELECT
        DATE(block_timestamp) AS date
        , contract_address
        , SUM(CASE WHEN from_address = '0x0000000000000000000000000000000000000000' THEN raw_amount / POW(10, 18) ELSE 0 END) AS mints
        , SUM(CASE WHEN to_address = '0x0000000000000000000000000000000000000000' THEN raw_amount / POW(10, 18) ELSE 0 END) AS burns
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address IN (SELECT LOWER(address) FROM {{ ref("xstocks_tokens_evm") }})
      AND (from_address = '0x0000000000000000000000000000000000000000'
           OR to_address = '0x0000000000000000000000000000000000000000')
    GROUP BY 1, 2
)

, evm_excluded_flows AS (
    SELECT
        DATE(block_timestamp) AS date
        , contract_address
        , SUM(CASE WHEN to_address = '0x5f7a4c11bde4f218f0025ef444c369d838ffa2ad' THEN raw_amount / POW(10, 18) ELSE 0 END)
        - SUM(CASE WHEN from_address = '0x5f7a4c11bde4f218f0025ef444c369d838ffa2ad' THEN raw_amount / POW(10, 18) ELSE 0 END) AS excl_delta
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address IN (SELECT LOWER(address) FROM {{ ref("xstocks_tokens_evm") }})
      AND (from_address = '0x5f7a4c11bde4f218f0025ef444c369d838ffa2ad'
           OR to_address = '0x5f7a4c11bde4f218f0025ef444c369d838ffa2ad')
    GROUP BY 1, 2
)

, evm_date_spine AS (
    SELECT ds.date, xt.address AS contract_address, xt.symbol
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN {{ ref("xstocks_tokens_evm") }} xt
    WHERE ds.date >= (SELECT MIN(date) FROM evm_mint_burns)
      AND ds.date < TO_DATE(SYSDATE())
)

, evm_supply_daily AS (
    SELECT
        eds.date
        , eds.symbol
        , 'ethereum' AS chain
        , GREATEST(
            SUM(COALESCE(mb.mints, 0) - COALESCE(mb.burns, 0)) OVER (PARTITION BY eds.symbol ORDER BY eds.date)
            - SUM(COALESCE(ef.excl_delta, 0)) OVER (PARTITION BY eds.symbol ORDER BY eds.date)
          , 0) AS supply_native
    FROM evm_date_spine eds
    LEFT JOIN evm_mint_burns mb ON eds.date = mb.date AND LOWER(eds.contract_address) = mb.contract_address
    LEFT JOIN evm_excluded_flows ef ON eds.date = ef.date AND LOWER(eds.contract_address) = ef.contract_address
)

, evm_aum AS (
    SELECT
        s.date
        , s.chain
        , s.symbol
        , p.price
        , s.supply_native
    FROM evm_supply_daily s
    LEFT JOIN equity_prices p
        ON s.date = p.date
        AND LEFT(s.symbol, LENGTH(s.symbol) - 1) = p.ticker
    WHERE s.supply_native > 0
    {% if is_incremental() %}
      AND s.date >= (SELECT DATEADD('day', -5, MAX(date)) FROM {{ this }} WHERE chain = 'ethereum')
    {% endif %}
)

{# ── Combined SVM + EVM ── #}
, combined AS (
    SELECT date, chain, symbol, price, supply_native FROM svm_aum
    UNION ALL
    SELECT date, chain, symbol, price, supply_native FROM evm_aum
)

{# Forward-fill price for weekends/holidays/gaps at the final output level #}
, with_filled_price AS (
    SELECT
        date
        , chain
        , symbol
        , COALESCE(
            price
            , LAG(price) IGNORE NULLS OVER (PARTITION BY chain, symbol ORDER BY date)
        ) AS price
        , supply_native
    FROM combined
)

, final AS (
    SELECT
        date
        , chain
        , symbol
        , price
        , supply_native
        , supply_native - LAG(supply_native) OVER (PARTITION BY chain, symbol ORDER BY date) AS supply_native_net_change
        , ROUND(supply_native * price, 2) AS aum
        , ROUND(supply_native * price, 2) - LAG(ROUND(supply_native * price, 2)) OVER (PARTITION BY chain, symbol ORDER BY date) AS aum_net_change
    FROM with_filled_price
    WHERE price IS NOT NULL
)

SELECT *
FROM final
{% if is_incremental() %}
WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
