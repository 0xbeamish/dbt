{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="ORE"
    )
}}

WITH fees AS (
    select 
        date(block_timestamp) as date,
        sum(amount)  as fees_native
    FROM {{ source("SOLANA_FLIPSIDE", "fact_transfers") }} t 
    where mint = 'oreoU2P8bN6jkk3jbaiVxYnG1dCXcYxwhwyK9jSybcp' 
        and tx_to = '45db2FSR4mcXdSVVZbKbwojU6uYDpMyhpEi7cC8nHaWG'
        and date(block_timestamp) >= '2025-10-09'
        {% if is_incremental() %}
        and block_timestamp >= dateadd('day', -3, (select max(date) from {{ this }}))
        {% endif %}
    group by 1
)
SELECT
    f.date
    , f.fees_native
FROM fees f
