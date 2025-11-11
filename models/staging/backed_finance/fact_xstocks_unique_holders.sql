{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "token"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

WITH token_account_balances AS (
    SELECT
        b.date
        , b.token
        , b.address AS token_account
        , f.owner AS owner 
        , b.balance AS balance_native
    FROM {{ ref("fact_xstocks_balances") }} b
    INNER JOIN {{ source("SOLANA_FLIPSIDE", "fact_token_account_owners") }} f
        ON LOWER(b.address) = LOWER(f.account_address)
    {% if is_incremental() %}
        where b.date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
SELECT
    date
    , token
    , token_account
    , owner
    , balance_native
FROM token_account_balances
WHERE balance_native > 0
