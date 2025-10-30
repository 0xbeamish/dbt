{{
    config(
        materialized='incremental',
        unique_key='tx_id',
        snowflake_warehouse='BONK',
    )
}}

WITH ev AS (
      SELECT DISTINCT f.tx_id
      FROM {{ source('SOLANA_FLIPSIDE', 'fact_events') }} f
      CROSS JOIN TABLE(FLATTEN(INPUT => PARSE_JSON(f.instruction):accounts)) acc
      WHERE f.succeeded = TRUE
        AND acc.value::string IN (
          'FfYek5vEz23cMkWsdJwG2oa6EphsvXSHrGpdALN4g6W1',
          'BuM6KDpWiTcxvrpXywWFiw45R2RNH8WURdvqoTDV1BW4'
        )
        {% if is_incremental() %}
        and f.block_timestamp >= dateadd(day, -3, to_date(sysdate()))
        {% else %}
        and f.block_timestamp >= '2025-04-20'
    {% endif %}
    ),
t AS (
    SELECT
    tx_id,
    MIN(block_timestamp) AS ts,
    max(signers[0]::string) as swapper,
    SUM(
        IFF(
        tx_to = 'WLHv2UAZm6z4KyaaELi5pjdbJh6RESMva1Rnn8pJVVh'
        AND mint IN ('So11111111111111111111111111111111111111112',
                        'So11111111111111111111111111111111111111111'),
        amount, 0
        )
    ) AS sol_in,
    SUM(
        IFF(
        tx_from = 'WLHv2UAZm6z4KyaaELi5pjdbJh6RESMva1Rnn8pJVVh'
        AND mint IN ('So11111111111111111111111111111111111111112',
                        'So11111111111111111111111111111111111111111'),
        amount, 0
        )
    ) AS sol_out
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    WHERE (tx_from = 'WLHv2UAZm6z4KyaaELi5pjdbJh6RESMva1Rnn8pJVVh'
            OR tx_to   = 'WLHv2UAZm6z4KyaaELi5pjdbJh6RESMva1Rnn8pJVVh')
    {% if is_incremental() %}
        and block_timestamp >= dateadd(day, -3, to_date(sysdate()))
    {% else %}
        and block_timestamp >= '2025-04-20'
    {% endif %}
    
    GROUP BY tx_id
),
solana_prices AS (
    SELECT date, shifted_token_price_usd AS price
    FROM pc_dbt_db.prod.fact_coingecko_token_date_adjusted_gold
    WHERE coingecko_id = 'solana'
    AND date < DATEADD(day, -1, TO_DATE(SYSDATE()))
    UNION
    SELECT DATEADD(day, -1, TO_DATE(SYSDATE())) AS date, token_current_price AS price
    FROM pc_dbt_db.prod.fact_coingecko_token_realtime_data
    WHERE token_id = 'solana'
    UNION
    SELECT TO_DATE(SYSDATE()) AS date, token_current_price AS price
    FROM pc_dbt_db.prod.fact_coingecko_token_realtime_data
    WHERE token_id = 'solana'
),
per_tx AS (
    SELECT
    t.ts,
    t.ts::date AS date,
    t.tx_id,
    t.swapper,
    t.sol_in,
    t.sol_out,
    CASE
        WHEN t.sol_in > 0 AND t.sol_out > 0 THEN GREATEST(t.sol_in, t.sol_out)
        WHEN t.sol_in > 0 THEN t.sol_in
        ELSE t.sol_out
    END AS trade_sol
    FROM t
    JOIN ev USING (tx_id)
)
SELECT
    p.date as date,
    p.tx_id as tx_id,
    p.swapper as swapper,
    p.sol_in,
    p.sol_out,
    p.trade_sol,
    sp.price,
    p.trade_sol * sp.price AS trade_usd
FROM per_tx p
LEFT JOIN solana_prices sp
    ON sp.date = p.date
ORDER BY p.ts
