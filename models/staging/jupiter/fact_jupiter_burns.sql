{{
    config(
        materialized="incremental",
        unique_key=["tx_id", "index", "inner_index"],
        snowflake_warehouse="JUPITER"
    )
}}

SELECT 
    block_timestamp,
    tx_id,
    index,
    inner_index,
    burn_amount as burns_raw,
    burn_amount / pow(10, 6) as burns_native
FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
WHERE mint = 'JUPyiwrYJFskUPiHa7hkeR8VUtAeFoSYbKedZNsDvCN'
{% if is_incremental() %}
    AND block_timestamp > (SELECT DATEADD(day, -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}