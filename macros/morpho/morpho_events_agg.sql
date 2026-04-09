{% macro morpho_events_agg(chain, protocol_name) %}

{% set no_pendle_chains = ['katana', 'polygon', 'unichain', 'plume', 'worldchain', 'monad'] %}

WITH prices AS (
  {{ get_multiple_coingecko_price_with_latest(chain=chain) }}
),

prices_daily AS (
  SELECT
      LOWER(contract_address)       AS token,
      date                          AS day,
      symbol,
      decimals,
      price
  FROM prices
),

-- Blacklist of market IDs to exclude
blacklisted_markets AS (
  SELECT LOWER(market_id) AS id
  FROM (
    VALUES 
      --('0x495130878b7d2f1391e21589a8bcaef22cbc7e1fbbd6866127193b3cc239d8b1'),
      --('0xc576cddfd1ee8332d683417548801d6835fa15fb2332a647452248987a8eded3'),
      --('0xbe4c211adca4400078db69af91ea0df98401adb5959510ae99edd06fee5146f7'),
      --('0xab5423d55497b642df74011621b4c72a3c9b446e8800cf988644bcdbd747d58f'),
      ('0x102a18bd9ddc2183785f56826659f9f93cc99e8a51d0871eb0f141c6948b547f'),
      --('0x864c9b82eb066ae2c038ba763dfc0221001e62fc40925530056349633eb0a259'),
      --('0xb48bb53f0f2690c71e8813f2dc7ed6fca9ac4b0ace3faa37b4a8e5ece38fa1a2'),
      --('0x8411eeb07c8e32de0b3784b6b967346a45593bfd8baeb291cc209dc195c7b3ad'),
      ('0x1dca6989b0d2b0a546530b3a739e91402eee2e1536a2d3ded4f5ce589a9cd1c2')
  ) AS blacklist(market_id)
),

blue_market AS (
  SELECT
      LOWER(m.market_id)         AS id,
      LOWER(m.loan_token)        AS loan_token,
      LOWER(m.collateral_token)  AS collateral_token,
      m.lltv_percentage / 100.0  AS lltv
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_CreateMarket') }} m
  WHERE LOWER(m.market_id) NOT IN (SELECT id FROM blacklisted_markets)
),

supply_interactions AS (
  SELECT
      s.shares                        AS shares_amount,
      s.assets                        AS supply_amount,
      s.block_timestamp               AS time,
      LOWER(s.market_id)              AS id,
      LOWER(s.on_behalf)              AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      s.transaction_hash              AS hash,
      s.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_Supply') }} s
  JOIN blue_market bm ON LOWER(s.market_id) = bm.id

  UNION ALL

  SELECT
      - w.shares                      AS shares_amount,
      - w.assets                      AS supply_amount,
      w.block_timestamp               AS time,
      LOWER(w.market_id)              AS id,
      LOWER(w.on_behalf)              AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      w.transaction_hash              AS hash,
      w.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_Withdraw') }} w
  JOIN blue_market bm ON LOWER(w.market_id) = bm.id
),

supply_interests AS (
  SELECT
      0                                AS shares_amount,
      a.interest                       AS supply_amount,
      a.block_timestamp                AS time,
      LOWER(a.market_id)               AS id,
      '0x0000000000000000000000000000000000000000' AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      a.transaction_hash               AS hash,
      a.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_AccrueInterest') }} a
  JOIN blue_market bm ON LOWER(a.market_id) = bm.id
),

-- 4) Borrow (+) / Repay (-) on LOAN side (native units)
borrow_interactions AS (
  SELECT
      b.shares                        AS shares_amount,
      b.assets                        AS borrow_amount,
      b.block_timestamp               AS time,
      LOWER(b.market_id)              AS id,
      LOWER(b.on_behalf)              AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      b.transaction_hash              AS hash,
      b.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_Borrow') }} b
  JOIN blue_market bm ON LOWER(b.market_id) = bm.id

  UNION ALL

  SELECT
      - r.shares                      AS shares_amount,
      - r.assets                      AS borrow_amount,
      r.block_timestamp               AS time,
      LOWER(r.market_id)              AS id,
      LOWER(r.on_behalf)              AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      r.transaction_hash              AS hash,
      r.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_Repay') }} r
  JOIN blue_market bm ON LOWER(r.market_id) = bm.id
),

-- 5) Borrow interest (+) on LOAN side (native units)
borrow_interests AS (
  SELECT
      0                                AS shares_amount,
      a.interest                       AS borrow_amount,
      a.block_timestamp                AS time,
      LOWER(a.market_id)               AS id,
      '0x0000000000000000000000000000000000000000' AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      a.transaction_hash               AS hash,
      a.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_AccrueInterest') }} a
  JOIN blue_market bm ON LOWER(a.market_id) = bm.id
),

collat_interactions AS (
  SELECT
      sc.assets                       AS collat_amount,
      sc.block_timestamp              AS time,
      LOWER(sc.market_id)             AS id,
      LOWER(sc.on_behalf)             AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      sc.transaction_hash             AS hash,
      sc.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_SupplyCollateral') }} sc
  JOIN blue_market bm ON LOWER(sc.market_id) = bm.id

  UNION ALL

  SELECT
      - wc.assets                     AS collat_amount,
      wc.block_timestamp              AS time,
      LOWER(wc.market_id)             AS id,
      LOWER(wc.on_behalf)             AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      wc.transaction_hash             AS hash,
      wc.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_WithdrawCollateral') }} wc
  JOIN blue_market bm ON LOWER(wc.market_id) = bm.id
),

liquidations_repay_interactions AS (
  SELECT
      - l.repaid_shares               AS shares_amount,
      - l.repaid_assets_amount        AS borrow_amount,
      l.block_timestamp               AS time,
      LOWER(l.market_id)              AS id,
      LOWER(l.borrower)               AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      l.transaction_hash              AS hash,
      l.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_Liquidate') }} l
  JOIN blue_market bm ON LOWER(l.market_id) = bm.id
  WHERE l.repaid_assets_amount IS NOT NULL
),

liquidations_withdraw_collateral_interactions AS (
  SELECT
      0                                AS shares_amount,
      - l.seized_assets_amount         AS collat_amount,
      l.block_timestamp                AS time,
      LOWER(l.market_id)               AS id,
      LOWER(l.borrower)                AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      l.transaction_hash               AS hash,
      l.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_Liquidate') }} l
  JOIN blue_market bm ON LOWER(l.market_id) = bm.id
  WHERE l.seized_assets_amount IS NOT NULL
),

liquidations_bad_debt_interactions AS (
  SELECT
      - l.bad_debt_shares                      AS shares_amount,
      - l.bad_debt_assets_amount      AS supply_amount,
      l.block_timestamp               AS time,
      LOWER(l.market_id)               AS id,
      LOWER(l.borrower)               AS usr,
      bm.loan_token,
      bm.collateral_token,
      bm.lltv,
      l.transaction_hash              AS hash,
      l.event_index
  FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_Liquidate') }} l
  JOIN blue_market bm ON LOWER(l.market_id) = bm.id
  WHERE l.bad_debt_assets_amount IS NOT NULL
),

base AS (
  SELECT
      /* amounts (native) */
      COALESCE(borrow_amount, 0)  AS borrow_amount,
      0 AS supply_amount,
      0  AS collat_amount,
      /* keys */
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'borrow' AS action
  FROM borrow_interactions

  UNION ALL
  SELECT
      COALESCE(borrow_amount, 0),
      0,
      0,
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'borrow interest' AS action
  FROM borrow_interests

  UNION ALL
  SELECT
      0,
      0,
      COALESCE(collat_amount, 0),
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'collat' AS action
  FROM collat_interactions

  UNION ALL
  SELECT
      0,
      COALESCE(supply_amount, 0),
      0,
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'supply' AS action
  FROM supply_interactions

  UNION ALL
  SELECT
      0,
      COALESCE(supply_amount, 0),
      0,
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'supply interest' AS action
  FROM supply_interests

  UNION ALL
  SELECT
      COALESCE(borrow_amount, 0),
      0,
      0,
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'liq borrow' AS action
  FROM liquidations_repay_interactions

  UNION ALL
  SELECT
      0,
      0,
      COALESCE(collat_amount, 0),
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'liq collat' AS action
  FROM liquidations_withdraw_collateral_interactions

  UNION ALL
  SELECT
      0,
      COALESCE(supply_amount, 0),
      0,
      time,
      id,
      usr,
      loan_token,
      collateral_token,
      lltv,
      hash,
      event_index,
      'liq supply' AS action
  FROM liquidations_bad_debt_interactions
)

{% if chain not in no_pendle_chains %}
, pendle_assets AS (
    SELECT
        DISTINCT
        chain,
        pt_address,
        sy_address,
        yield_token,
        pt.symbol as pt_symbol
    FROM 
        {{ ref('fact_pendle_sy_info') }}
    LEFT JOIN {{ ref('dim_pendle_ethereum_market_metadata') }} USING(sy_address)
    LEFT JOIN {{ ref('dim_pendle_pt_metadata') }} pt USING(pt_address)
    WHERE yield_token is not null
)
{% endif %}

,final_priced AS (
  SELECT
      b.*
      -- derive the calendar day to match prices
      , DATE_TRUNC('day', b.time)                                        AS day
      -- loan token price (for borrow/supply)
      , pl.symbol                                                        AS loan_symbol
      , pl.decimals                                                      AS loan_decimals
      , pl.price                                                         AS loan_price
      -- collateral token price (for collateral flows)
      {% if chain not in no_pendle_chains %}
      , coalesce(pc.symbol, p.pt_symbol)                                                        AS collateral_symbol
      , pc.decimals                                                      AS collateral_decimals
      , pc.price                                                         AS collateral_price
      {% else %}
      , pc.symbol                                                        AS collateral_symbol
      , pc.decimals                                                      AS collateral_decimals
      , pc.price                                                         AS collateral_price
      {% endif %}
      -- amounts (USD)
      , b.borrow_amount * pl.price            AS borrow_amount_usd
      , b.supply_amount * pl.price            AS supply_amount_usd
      , b.collat_amount * pc.price         AS collat_amount_usd
  FROM base b
  LEFT JOIN prices_daily pl
    ON pl.token = b.loan_token
   AND pl.day = DATE_TRUNC('day', b.time)
{% if chain not in no_pendle_chains %}
  LEFT JOIN pendle_assets p ON pt_address = b.collateral_token AND p.chain = '{{ chain }}'
  LEFT JOIN prices_daily pc
    ON (pc.token = b.collateral_token or lower(pc.token) = lower(p.yield_token))
   AND pc.day = DATE_TRUNC('day', b.time)
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY b.hash, b.event_index, b.action
    ORDER BY CASE WHEN pc.token = b.collateral_token THEN 0 ELSE 1 END
  ) = 1
{% else %}
  LEFT JOIN prices_daily pc
    ON pc.token = b.collateral_token
   AND pc.day = DATE_TRUNC('day', b.time)
{% endif %}

)

SELECT
   time as block_timestamp,
   hash as transaction_hash,
   event_index,
   '{{ chain }}' as chain,
   id,
   usr,
   borrow_amount_usd,
   supply_amount_usd,
   collat_amount_usd,
   borrow_amount,
   supply_amount,
   collat_amount,
   action,
   collateral_symbol,
   collateral_token,
   loan_symbol,
   loan_token,
   lltv,
   CONCAT(
       collateral_symbol,
       '/',
       loan_symbol,
       '(',
       TO_VARCHAR(ROUND(100 * lltv, 1)),
       '%)'
   ) AS market_name
FROM final_priced
WHERE collateral_token <> '0xda1c2c3c8fad503662e41e324fc644dc2c5e0ccd'
{% if is_incremental() %}
  AND block_timestamp >= (SELECT DATEADD(day, -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}
ORDER BY block_timestamp DESC

{% endmacro %}