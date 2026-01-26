{{ config(
    materialized = "incremental",
    unique_key = "tx_hash",
    snowflake_warehouse = "BAM_TRANSACTION_XLG",
    incremental_predicates = [ " DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate()) OR DBT_INTERNAL_DEST.contract_last_updated_timestamp >= dateadd(day, -5, sysdate()) " ]
) }}

WITH new_contracts AS (
    SELECT
        DISTINCT address,
        contract.name,
        contract.chain,
        contract.artemis_category_id AS category,
        contract.artemis_sub_category_id AS sub_category,
        contract.artemis_application_id AS app,
        contract.friendly_name,
        contract.last_updated
    FROM
        {{ ref("dim_all_addresses_labeled_silver") }} AS contract
    WHERE
        chain = 'tron'
),
-- We dont want to 0x. We use tron scan to map things and use the tron address format (from and to)
-- Tron Address has a unique format starting with T and NOT 0x
transactions AS (
    select 
        *
    from sonarx_tron.tron_share.transactions
    WHERE
        1 = 1
{% if is_incremental() %}
-- this filter will only be applied on an incremental run
AND datetime >= (
    SELECT
        DATEADD('day', -3, MAX(block_timestamp))
    FROM
        {{ this }})
{% endif %}
),
transactions_with_contracts AS (
    SELECT
        concat('0x', transaction_hash) AS tx_hash,
        COALESCE(
            t.trx_to_address,
            t.trx_contract_address, 
            t.trx_from_address, 
            t.trx_owner_address
        ) AS contract_address,
        datetime as block_timestamp,
        DATE_TRUNC(
            'day',
            datetime
        ) raw_date,
        coalesce(t.trx_from_address, t.trx_owner_address) as from_address,
        'tron' AS chain,
        new_contracts.name,
        new_contracts.app,
        new_contracts.friendly_name,
        new_contracts.sub_category,
        new_contracts.last_updated AS contract_last_updated_timestamp,
        -- Check labeled categories first, then fall back to EOA for simple transfers
        -- This ensures labeled contracts aren't incorrectly classified as EOA
        CASE
            WHEN t.token_address = '0xtrooooooooooooooooooooooooooooooooooooon'
            and t.contract_type = 'TransferContract' THEN 'EOA'
            WHEN new_contracts.category IS NOT NULL THEN new_contracts.category
            ELSE NULL
        END AS category,
        CAST(CURRENT_TIMESTAMP() AS timestamp_ntz) AS last_updated_timestamp,
        t.fee::DOUBLE as tx_fee,
        t.usd_fee::DOUBLE as gas_usd,
        t.raw_data_hex as input,
        t.value
    FROM
        transactions t
        LEFT JOIN new_contracts
        ON LOWER(
            coalesce(t.trx_to_address, t.trx_contract_address, t.trx_from_address, t.trx_owner_address)
        ) = LOWER(
            new_contracts.address
        )
    ),

{% if is_incremental() %}
new_contracts_incremental AS (
    SELECT
        *
    FROM
        new_contracts
    WHERE
        last_updated >= (
            SELECT
                DATEADD('day', -3, MAX(last_updated_timestamp))
            FROM
                {{ this }})
        ),
        updated_contract_transactions AS (
            SELECT
                t.tx_hash,
                t.contract_address,
                t.block_timestamp,
                t.raw_date,
                t.from_address,
                t.chain,
                c.name,
                c.app,
                c.friendly_name,
                c.sub_category,
                c.last_updated AS contract_last_updated_timestamp,
                coalesce(c.category, t.category) AS category,
                CAST(CURRENT_TIMESTAMP() AS timestamp_ntz) AS last_updated_timestamp,
                t.tx_fee,
                t.gas_usd,
                t.input,
                t.value
            FROM
                {{ this }} AS t
                INNER JOIN new_contracts_incremental c
                ON LOWER(
                    t.contract_address
                ) = LOWER(
                    c.address
                )
        ),
    {% endif %}

    final_table AS (
        SELECT
            tx_hash,
            MAX(contract_address) AS contract_address,
            MAX(block_timestamp) AS block_timestamp,
            MAX(raw_date) AS raw_date,
            MAX(from_address) AS from_address,
            MAX(chain) AS chain,
            MAX(NAME) AS NAME,
            MAX(app) AS app,
            MAX(friendly_name) AS friendly_name,
            MAX(sub_category) AS sub_category,
            MAX(contract_last_updated_timestamp) AS contract_last_updated_timestamp,
            MAX(category) AS category,
            MAX(last_updated_timestamp) AS last_updated_timestamp,
            MAX(tx_fee) AS tx_fee,
            MAX(gas_usd) AS gas_usd,
            MAX(input) AS input,
            MAX(VALUE) AS VALUE
        FROM
            (
                SELECT
                    *
                FROM
                    transactions_with_contracts

{% if is_incremental() %}
UNION ALL
SELECT
    u.*
FROM
    updated_contract_transactions u
WHERE
    NOT EXISTS (
        SELECT
            1
        FROM
            transactions_with_contracts t
        WHERE
            t.tx_hash = u.tx_hash
    )
{% endif %}
) grouped
GROUP BY
    tx_hash
)
SELECT
    *,
    NULL AS balance_usd,
    -- got from balances table for sybil model
    NULL AS native_token_balance,
    -- got from balances table for sybil model
    NULL AS stablecoin_balance,
    -- got from balances table for sybil model
    NULL AS user_type,
    NULL AS probability,
    NULL AS engagement_type
FROM
    final_table
