{{ config(materialized="table", snowflake_warehouse="BACKED_FINANCE") }}

WITH token_accounts AS (
    SELECT DISTINCT address, contract_address
    FROM {{ ref("fact_xstocks_balances") }}
),

xstocks_pool_token_accounts AS (
    SELECT
        f.owner AS xstocks_pool_account,
        f.account_address AS xstocks_token_account, 
        t.contract_address AS xstocks_token_contract_address
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_account_owners") }} f
    INNER JOIN token_accounts t
        ON t.address = f.account_address
),

dex_program_accounts AS (
    SELECT
        f.owner AS program_id,
        f.account_address AS pool_account
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_account_owners") }} f
    WHERE f.owner IN (
        'CAMMCzo5YL8w4VFF8KVHrK22GGUsp5VTaW7grrKgrWqK', -- Raydium
        'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc', -- Orca
        'LBUZKhRxPF3XUpBCjp4YzTKgLccjZhTSDM9YuVaPwxo' -- Meteora
    )
)

SELECT
    d.program_id,
    x.xstocks_pool_account,
    x.xstocks_token_account,
    x.xstocks_token_contract_address,
    CASE
        WHEN d.program_id = 'CAMMCzo5YL8w4VFF8KVHrK22GGUsp5VTaW7grrKgrWqK' THEN 'raydium'
        WHEN d.program_id = 'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc' THEN 'orca'
        WHEN d.program_id = 'LBUZKhRxPF3XUpBCjp4YzTKgLccjZhTSDM9YuVaPwxo' THEN 'meteora'
    END AS application_id
FROM dex_program_accounts d
INNER JOIN xstocks_pool_token_accounts x
    ON d.pool_account = x.xstocks_pool_account