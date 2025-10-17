{{
    config(
        materialized="table",
        snowflake_warehouse="ETHERFI"
    )
}}

SELECT 
    a.value:date::date as date,
    a.value:block_number as block_number,
    a.value:balance_raw::decimal as balance_raw,
    a.value:balance_type::string as balance_type,
    a.value:contract_address::string as contract_address,
    a.value:holder_address::string as holder_address,
    a.value:wsteth_exchange_rate::decimal as wsteth_exchange_rate
FROM {{ source("PROD_LANDING", "raw_etherfi_steth_holdings_data") }},
lateral flatten (input => parse_json(source_json)) a
QUALIFY row_number() over (partition by a.value:date, a.value:contract_address, a.value:holder_address order by extraction_date desc) = 1
ORDER BY 1 ASC