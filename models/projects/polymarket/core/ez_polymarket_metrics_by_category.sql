{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
        database="POLYMARKET",
        schema="core",
        alias="ez_metrics_by_category",
        tags=["ez_metrics"]
    )
}}

WITH base AS (
  SELECT
    DATE_TRUNC('day', FILL_TIMESTAMP) AS date,
    ORDER_ID,
    MAX(
      CASE
        WHEN LOWER(TO_VARCHAR(MAKER_ASSET_ID)) IN ('0','0x0')
          THEN maker_amount_filled
        ELSE taker_amount_filled
      END
    ) / 1e6 AS volume,
    TAGS
  FROM PC_DBT_DB.PROD.FACT_POLYMARKET_ORDER_FILLED
  GROUP BY 1, 2, 4
),
tags_classified AS (
  SELECT
    date,
    ORDER_ID,
    volume,
    CASE
      WHEN ILIKE(tag.value::string, '%politic%')
        OR ILIKE(tag.value::string, '%election%')
        OR ILIKE(tag.value::string, '%government%')
        OR ILIKE(tag.value::string, '%senate%')
        OR ILIKE(tag.value::string, '%president%')
        OR ILIKE(tag.value::string, '%congress%')
        OR ILIKE(tag.value::string, '%vote%')
        THEN 'politics'
      WHEN ILIKE(tag.value::string, '%crypto%')
        OR ILIKE(tag.value::string, '%bitcoin%')
        OR ILIKE(tag.value::string, '%ethereum%')
        OR ILIKE(tag.value::string, '%solana%')
        OR ILIKE(tag.value::string, '%defi%')
        OR ILIKE(tag.value::string, '%nft%')
        OR ILIKE(tag.value::string, '%blockchain%')
        THEN 'crypto'
      WHEN ILIKE(tag.value::string, '%sport%')
        OR ILIKE(tag.value::string, '%football%')
        OR ILIKE(tag.value::string, '%soccer%')
        OR ILIKE(tag.value::string, '%basketball%')
        OR ILIKE(tag.value::string, '%baseball%')
        OR ILIKE(tag.value::string, '%tennis%')
        OR ILIKE(tag.value::string, '%golf%')
        OR ILIKE(tag.value::string, '%nfl%')
        OR ILIKE(tag.value::string, '%nba%')
        OR ILIKE(tag.value::string, '%mlb%')
        OR ILIKE(tag.value::string, '%fifa%')
        THEN 'sports'
      ELSE 'other'
    END AS tag,
    CASE
      WHEN ILIKE(tag.value::string, '%politic%')
        OR ILIKE(tag.value::string, '%election%')
        OR ILIKE(tag.value::string, '%government%')
        OR ILIKE(tag.value::string, '%senate%')
        OR ILIKE(tag.value::string, '%president%')
        OR ILIKE(tag.value::string, '%congress%')
        OR ILIKE(tag.value::string, '%vote%')
        THEN 1
      WHEN ILIKE(tag.value::string, '%crypto%')
        OR ILIKE(tag.value::string, '%bitcoin%')
        OR ILIKE(tag.value::string, '%ethereum%')
        OR ILIKE(tag.value::string, '%solana%')
        OR ILIKE(tag.value::string, '%defi%')
        OR ILIKE(tag.value::string, '%nft%')
        OR ILIKE(tag.value::string, '%blockchain%')
        THEN 2
      WHEN ILIKE(tag.value::string, '%sport%')
        OR ILIKE(tag.value::string, '%football%')
        OR ILIKE(tag.value::string, '%soccer%')
        OR ILIKE(tag.value::string, '%basketball%')
        OR ILIKE(tag.value::string, '%baseball%')
        OR ILIKE(tag.value::string, '%tennis%')
        OR ILIKE(tag.value::string, '%golf%')
        OR ILIKE(tag.value::string, '%nfl%')
        OR ILIKE(tag.value::string, '%nba%')
        OR ILIKE(tag.value::string, '%mlb%')
        OR ILIKE(tag.value::string, '%fifa%')
        THEN 3
      ELSE 4
    END AS prio
  FROM base,
       LATERAL FLATTEN(input => base.TAGS, outer => TRUE) tag
),
per_order AS (
  SELECT
    date,
    ORDER_ID,
    MAX(volume) AS volume,
    tag,
    ROW_NUMBER() OVER (PARTITION BY date, ORDER_ID ORDER BY prio ASC) AS rn
  FROM tags_classified
  GROUP BY date, ORDER_ID, tag, prio
)
SELECT
  date,
  tag as category,
  SUM(volume) AS spot_volume,
  COUNT(DISTINCT ORDER_ID) AS spot_txns
FROM per_order
WHERE rn = 1
GROUP BY date, tag
ORDER BY date DESC, spot_volume DESC