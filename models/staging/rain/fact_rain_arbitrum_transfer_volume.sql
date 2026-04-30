{{ config(
    materialized="table",
    snowflake_warehouse='ARBITRUM'
) }}
SELECT 
    DATE(transfers.block_timestamp) as date,
    SUM(transfers.amount) as daily_total_volume_usd,
    COUNT(*) as transaction_count
FROM 
    {{ref("fact_arbitrum_stablecoin_transfers")}} AS transfers
WHERE 
    LOWER(transfers.to_address) = '0xae51564961886aee70941d69a4f5968c96007200'
GROUP BY 
    DATE(transfers.block_timestamp)
ORDER BY 
    date DESC
