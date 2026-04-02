{{
    config(
        materialized="incremental",
        incremental_strategy="delete+insert",
        unique_key=["date", "symbol"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

{#
    xStocks unique holders per token per day.
    Uses FACT_TOKEN_DAILY_BALANCES directly (no ghost balance issue).
    Excludes token owner addresses to match Dune methodology.
#}

SELECT
    b.balance_date AS date
    , xt.symbol
    , COUNT(DISTINCT b.owner) AS unique_holders
    , COUNT(DISTINCT CASE
        WHEN b.owner IN (SELECT address FROM {{ ref("xstocks_labeled_wallets") }})
        THEN NULL ELSE b.owner
    END) AS unique_holders_excl_labeled
FROM {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }} b
INNER JOIN {{ ref("xstocks_tokens") }} xt
    ON b.mint = xt.address
WHERE b.amount > 0
  AND b.owner NOT IN (
      'S7vYFFWH6BjJyEsdrPQpqpYTqLTrPRK6KW3VwsJuRaS',
      'HmMxmEjTbpGqgDsCCmgNfQKCbeH6QcGe1xKn9UXqXFqk'
  )
  {% if is_incremental() %}
    AND b.balance_date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
  {% endif %}
GROUP BY 1, 2
