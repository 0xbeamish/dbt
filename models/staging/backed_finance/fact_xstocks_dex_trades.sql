{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        unique_key="unique_id",
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

WITH
    pool_accounts AS (
        SELECT
            xstocks_pool_account,
            xstocks_token_contract_address,
            application_id
        FROM {{ ref("dim_xstocks_token_pool_accounts") }}
    ),

    all_transfers_from_xstocks_pool AS (
        SELECT DISTINCT
            DATE(t.block_timestamp) AS date,
            x.application_id,
            t.transaction_hash,
            t.transaction_hash || '.' || t.event_index AS unique_id,
            t.from_address,
            t.to_address,
            t.contract_address,
            t.amount_native AS amount_native,
            t.amount AS amount,
            t.price AS price
        FROM {{ ref("fact_solana_token_transfers") }} t
        INNER JOIN pool_accounts x
            ON x.xstocks_pool_account = t.from_address
        {% if is_incremental() %}
            WHERE DATE(t.block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    ),

    all_transfers_to_xstocks_pool AS (
        SELECT DISTINCT
            DATE(t.block_timestamp) AS date,
            x.application_id,
            t.transaction_hash,
            t.from_address,
            t.to_address,
            t.contract_address,
            t.amount_native AS amount_native,
            t.amount AS amount,
            t.price AS price
        FROM {{ ref("fact_solana_token_transfers") }} t
        INNER JOIN pool_accounts x
            ON x.xstocks_pool_account = t.to_address
        {% if is_incremental() %}
            WHERE DATE(t.block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    )

SELECT DISTINCT
    t_from.date,
    t_from.application_id AS application_id,
    t_from.unique_id,
    t_from.transaction_hash,
    COALESCE(t_from.from_address, t_to.to_address) AS pool_address,
    COALESCE(t_from.to_address, t_to.from_address) AS user_address,
    t_from.contract_address AS contract_address_a,
    t_to.contract_address AS contract_address_b,
    t_from.amount_native AS amount_native_a,
    t_to.amount_native AS amount_native_b,
    t_from.amount AS amount_a,
    t_to.amount AS amount_b,
    t_from.price AS price_a,
    t_to.price AS price_b
FROM all_transfers_from_xstocks_pool t_from
JOIN all_transfers_to_xstocks_pool t_to
    ON t_from.date = t_to.date
    AND t_from.application_id = t_to.application_id
    AND t_from.transaction_hash = t_to.transaction_hash
    AND t_from.from_address = t_to.to_address
    AND t_from.to_address = t_to.from_address
    AND t_from.contract_address != t_to.contract_address
INNER JOIN pool_accounts x
    ON t_from.contract_address = x.xstocks_token_contract_address OR t_to.contract_address = x.xstocks_token_contract_address
QUALIFY ROW_NUMBER() OVER (PARTITION BY t_from.unique_id ORDER BY t_from.date DESC, t_from.transaction_hash) = 1
