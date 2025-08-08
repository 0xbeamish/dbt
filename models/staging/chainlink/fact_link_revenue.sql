{{config(
    materialized = 'table'
)}}


SELECT 
    block_timestamp::date AS date,
    SUM(amount_usd) as amount
FROM ETHEREUM_FLIPSIDE.CORE.EZ_TOKEN_TRANSFERS
WHERE lower(to_address) IN (
    lower('0x9A709B7B69EA42D5eeb1ceBC48674C69E1569eC6')
    )
AND CONTRACT_ADDRESS = lower('0x514910771AF9Ca656af840dff83E8264EcF986CA')
GROUP BY date