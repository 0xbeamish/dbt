{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

SELECT 
    ab.date
    , 'ethereum' as chain
    , ab.token
    , ab.contract_address
    , ab.address as gm_token_holder
FROM {{ ref("fact_ondo_ethereum_address_balances") }} ab
WHERE 1=1
    AND ab.balance > 0

UNION ALL 

SELECT 
    ab.date
    , 'bsc' as chain
    , ab.token
    , ab.contract_address
    , ab.address as gm_token_holder
FROM {{ ref("fact_ondo_bsc_address_balances") }} ab
WHERE 1=1
    AND ab.balance > 0