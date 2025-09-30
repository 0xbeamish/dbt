{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="PERPETUAL_PROTOCOL",
    )
}}

SELECT 
    block_timestamp::date as date,
    sum(amount_native) as active_revenue -- Use amount_native due to missing pricing data (using `amount` would be incorrect due to missing data)
FROM {{ ref("fact_optimism_token_transfers") }}
WHERE lower(to_address) = lower('0x142408558527b1a63B736252472e35E1110829Cc') -- FeeDistributor contract which manages fees for vePERP
and lower(contract_address) = lower('0x7f5c764cbc14f9669b88837ca1490cca17c31607') -- USDC.e contract
{% if is_incremental() %}
    and block_timestamp::date >= (select dateadd(day, -2, max(date)) from {{ this }})
{% endif %}
GROUP BY 1