{{
    config(
        materialized="incremental",
        unique_key="day",
        snowflake_warehouse="COLLECTOR_CRYPT",
    )
}}

{% if is_incremental() %}
    {% set cutoff_query %}
        select dateadd('day', -3, max(day)) from {{ this }}
    {% endset %}
    {% set cutoff = run_query(cutoff_query).columns[0][0] %}
{% endif %}

WITH gacha_in AS (
  SELECT
    DATE_TRUNC('day', BLOCK_TIMESTAMP) AS day,
    MINT AS token_mint_address,
    TX_TO AS to_owner,
    SUM(AMOUNT) AS inflow
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
  WHERE TX_TO = 'GachazZscHZ5bn3vnq1yEC4zpYdhAYJBzuKJwSJksc9z'
    AND TX_FROM NOT IN ('BAxTk97HsaJqbnbFmTiQTaL4KSRvJ8Y65ArZCsP6vA5M',
                            '21KhtC7y2JGYvwc8dcGqTdbrudbM8fgMPJsVwxRQqdY8',
                            'DFEstpYN3fsz93AC9v2ujzPPngPgodqH2xxopuyfSsAE',
                            'HW2HRqN1pXQGH9GfP9xet4XwqtLqFyYGDNRKjUAVgh9u',
                        'HighJBfnAaqH9cKkeMErQFJZ4ATxQJwxqFupX6zaKTns',
                        'LGNDXqcm6U57QQ6Ad7icZ6oizkAVKRWrw97KwZy5nVf',
                    'EpicWWZspT1trKndbDDr29ULViN56rN5vofWSKZp8ePF',
                    'Mid9NeCpPNxP59fAdsLgMLy7BYexxXFw52ZP58Jrney',
                    'Lowq9dkpY43VpjfYeRjtKfGA6JtB7HaMmwQgXkjHLvN')
    AND MINT = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    AND amount in (50, 250)
    {% if is_incremental() %}
        AND BLOCK_TIMESTAMP >= '{{ cutoff }}'
    {% endif %}
  GROUP BY 1, 2, 3
),
fees AS (
  SELECT
    DATE_TRUNC('day', BLOCK_TIMESTAMP) AS day,
    MINT AS token_mint_address,
    TX_TO AS to_owner,
    SUM(AMOUNT) AS inflow
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
  WHERE TX_TO = 'DQPERZ9e86pNJ4mhUnCEP8V75yxZofsipoVrRWT5Wdxd'
    AND MINT = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    {% if is_incremental() %}
        AND BLOCK_TIMESTAMP >= '{{ cutoff }}'
    {% endif %}
  GROUP BY 1, 2, 3
),
buyback AS (
  SELECT
    DATE_TRUNC('day', BLOCK_TIMESTAMP) AS day,
    MINT AS token_mint_address,
    TX_FROM AS from_owner,
    SUM(AMOUNT) AS buyback
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
  WHERE TX_FROM = 'GachazZscHZ5bn3vnq1yEC4zpYdhAYJBzuKJwSJksc9z'
    AND TX_TO NOT IN (
      'BAxTk97HsaJqbnbFmTiQTaL4KSRvJ8Y65ArZCsP6vA5M',
      '21KhtC7y2JGYvwc8dcGqTdbrudbM8fgMPJsVwxRQqdY8',
      'DFEstpYN3fsz93AC9v2ujzPPngPgodqH2xxopuyfSsAE',
      'HW2HRqN1pXQGH9GfP9xet4XwqtLqFyYGDNRKjUAVgh9u',
      'HighJBfnAaqH9cKkeMErQFJZ4ATxQJwxqFupX6zaKTns',
      'LGNDXqcm6U57QQ6Ad7icZ6oizkAVKRWrw97KwZy5nVf',
      'EpicWWZspT1trKndbDDr29ULViN56rN5vofWSKZp8ePF',
      'Mid9NeCpPNxP59fAdsLgMLy7BYexxXFw52ZP58Jrney',
      'Lowq9dkpY43VpjfYeRjtKfGA6JtB7HaMmwQgXkjHLvN'
    )
    AND MINT = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    {% if is_incremental() %}
        AND BLOCK_TIMESTAMP >= '{{ cutoff }}'
    {% endif %}
  GROUP BY 1, 2, 3
),
revenue_daily AS (
  SELECT
    a.day,
    a.inflow AS gacha_spend,
    COALESCE(b.inflow, 0) AS fees_royalty,
    COALESCE(c.buyback, 0) * -1 AS buyback,
    a.inflow + COALESCE(b.inflow, 0) - COALESCE(c.buyback, 0) AS net_revenue
  FROM gacha_in a
  LEFT JOIN fees b
    ON a.day = b.day
  LEFT JOIN buyback c
    ON a.day = c.day
)
SELECT
  day,
  gacha_spend,
  fees_royalty,
  buyback,
  net_revenue
FROM revenue_daily
