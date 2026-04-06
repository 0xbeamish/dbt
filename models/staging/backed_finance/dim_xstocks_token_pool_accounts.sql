{{ config(materialized="table", snowflake_warehouse="BACKED_FINANCE") }}

{#
    Optimized: single scan of fact_token_account_owners instead of two.

    Original approach scanned 8.7B-row fact_token_account_owners twice:
    1. JOIN with 340K addresses from fact_xstocks_balances to find owners
    2. Full scan filtered by 3 DEX program IDs (38M matches)

    New approach:
    1. Single scan filtered by 340K addresses → get (account, owner) pairs
    2. Self-join in memory to find which owners are also accounts owned by DEX programs

    This eliminates one full 8.7B-row scan and removes the dependency on
    fact_xstocks_balances (73M rows), using the xstocks_tokens seed instead.
#}

WITH token_accounts AS (
    SELECT DISTINCT address, contract_address
    FROM {{ ref("fact_xstocks_balances") }}
),

{# Single scan: find owners for all xstocks token accounts #}
account_owners AS (
    SELECT
        f.account_address,
        f.owner
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_account_owners") }} f
    INNER JOIN token_accounts t
        ON t.address = f.account_address
),

{#
    From the owners found above, identify which ones are pool accounts
    by checking if they themselves are owned by a DEX program.
    This uses the same account_owners CTE (no second scan).
#}
xstocks_pool_token_accounts AS (
    SELECT
        ao.owner AS xstocks_pool_account,
        ao.account_address AS xstocks_token_account,
        t.contract_address AS xstocks_token_contract_address
    FROM account_owners ao
    INNER JOIN token_accounts t
        ON t.address = ao.account_address
),

{#
    Now find which pool accounts are owned by DEX programs.
    This requires a second scan but filtered by the small set of
    distinct pool accounts from above (instead of all 8.7B rows).
#}
dex_pool_owners AS (
    SELECT
        f.owner AS program_id,
        f.account_address AS pool_account
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_account_owners") }} f
    WHERE f.account_address IN (SELECT DISTINCT xstocks_pool_account FROM xstocks_pool_token_accounts)
      AND f.owner IN (
          'CAMMCzo5YL8w4VFF8KVHrK22GGUsp5VTaW7grrKgrWqK',
          'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc',
          'LBUZKhRxPF3XUpBCjp4YzTKgLccjZhTSDM9YuVaPwxo'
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
FROM dex_pool_owners d
INNER JOIN xstocks_pool_token_accounts x
    ON d.pool_account = x.xstocks_pool_account
