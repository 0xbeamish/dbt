-- fact_etherfi_vault_fees

{{
    config(
        materialized="table",
        snowflake_warehouse="ETHERFI"
    )
}}

with processed_vault_data as (
    SELECT 
        a.value:date::date as date,
        a.value:block_number::int as block_number,
        a.value:vault_name::string as vault_name,
        a.value:vault_address::string as vault_address,
        a.value:accountant_address::string as accountant_address,
        a.value:vault_version::string as vault_version,
        a.value:base_asset_address::string as base_asset_address,
        a.value:total_supply_raw::string as total_supply_raw,
        a.value:rate_raw::string as rate_raw,
        a.value:management_fee_bps::int as management_fee_bps,
        a.value:management_fee_pct::decimal as management_fee_pct,
        a.value:daily_fee_amount_raw::string as daily_fee_amount_raw,
        a.value:daily_fee_amount_native::decimal as daily_fee_amount_native
    FROM {{ source("PROD_LANDING", "raw_etherfi_vault_revenue_data") }},
    lateral flatten (input => parse_json(source_json)) a
    QUALIFY row_number() over (partition by a.value:date, a.value:vault_address order by extraction_date desc) = 1
    ORDER BY 1 ASC
)

SELECT
    date as block_timestamp,
    NULL as transaction_hash,
    NULL as event_index,
    NULL as block_number,
    lower(base_asset_address) as contract_address,
    'LIQUID_VAULT_FEES' as fee_source,
    CONCAT(vault_name, ' Management Fees') as revenue_source,
    'protocol_revenue' as revenue_type,
    NULL as amount_raw, -- Hardcoded to NULL because number is too big to handle
    daily_fee_amount_native as amount_native,
    daily_fee_amount_native / POWER(10, 18) * COALESCE(p.price, 0) as amount_usd
FROM processed_vault_data v
LEFT JOIN {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p 
    ON lower(p.token_address) = lower(v.base_asset_address) 
    AND p.hour = DATE_TRUNC('hour', v.date)
WHERE daily_fee_amount_native > 0