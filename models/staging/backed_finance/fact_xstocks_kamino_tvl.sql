{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="date",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

SELECT 
    date
    , token
    , address
    , SUM(balance_native) AS balance_native
    , SUM(balance) AS balance
FROM {{ ref("fact_xstocks_balances") }}
WHERE LOWER(address) IN (LOWER('AvhRUjab47DCo9efnzmDha8xUeQFEs36Yywv1x8t3T2W'), -- TSLAx Kamino Token Account
                        LOWER('29eAnrDKTwiWkBnx4HmVtdCS4BktzuVwQrffRfSbLhfq'), -- NVDAx Kamino Token Account
                        LOWER('AUmDGkQoKCDNqJh5V7FqDhsSLoJTwzznGRxaB3VXhynk'), -- SPYx Kamino Token Account
                        LOWER('CroPeg65qf4X1A9ihk1jKpZBt91PCrByfjDBH1MgKTcT'), -- QQQx Kamino Token Account
                        LOWER('5vjGDURj7kT6HZtoSmfG9NgTak7deQ9u3uWgdktXv32G'), -- GOOGLx Kamino Token Account
                        LOWER('duyJrSpdKsMjrrpDNvsRbvjBLnjq41q8JcvE9fBgQTD')) -- MSTRx Kamino Token Account
{% if is_incremental() %}
    where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
GROUP BY 1, 2, 3