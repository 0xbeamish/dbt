{{config(
    materialized = 'table',
    snowflake_warehouse = 'HEAVEN'
)}}


SELECT
    t.BLOCK_TIMESTAMP::date AS date,
    COUNT(*) AS tx_count,
    SUM(t.AMOUNT) AS total_amount
FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} t
WHERE t.TX_TO = '34h9xBFX2fTpVXW2XfeFLquJ5pp1mhfPTNqzfAHc8vpF'
    AND t.MINT    = 'LiGHtkg3uTa9836RaNkKLLriqTNRcMdRAhqjGWNv777'
GROUP BY date