{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "token_account", "owner"],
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
        , f.modified_timestamp AS modified_timestamp
    FROM {{ ref("fact_xstocks_balances") }} b
    INNER JOIN {{ source("SOLANA_FLIPSIDE", "fact_token_account_owners") }} f
        ON LOWER(b.address) = LOWER(f.account_address)
    {% if is_incremental() %}
        where b.date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, token_account, owner ORDER BY modified_timestamp DESC) = 1
)
SELECT
    date
    , token
    , token_account
    , owner
    , balance_native
FROM token_account_balances
WHERE balance_native > 0
