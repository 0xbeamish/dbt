{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="OPINION",
    )
}}

WITH data as (
    SELECT 
        block_timestamp::date as date,
        balance_token / 1e18 as open_interest
    FROM {{ ref('fact_bsc_address_balances_by_token') }} 
    WHERE lower(address) = lower('0xAD1a38cEc043e70E83a3eC30443dB285ED10D774') 
    AND lower(contract_address) = lower('0x55d398326f99059fF775485246999027B3197955')
    {% if is_incremental() %}
            and date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
SELECT 
    date,
    MAX(open_interest) as open_interest
FROM data
GROUP BY date
ORDER BY date