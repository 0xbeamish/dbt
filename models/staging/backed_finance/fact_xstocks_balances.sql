{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="unique_id",
        on_schema_change="append_new_columns",
        snowflake_warehouse="BACKED_FINANCE"
    ) 
}}

WITH

-- =====================
-- CURRENT TABLE (for incremental merge)
-- =====================
current_table AS (
    {% if is_incremental() %}
        SELECT 
            date,
            contract_address,
            symbol AS token,
            address,
            balance_raw,
            balance_native,
            price,
            balance,
            chain,
            unique_id
        FROM {{ this }}
    {% else %}
        SELECT 
            NULL AS date,
            NULL AS contract_address,
            NULL AS token,
            NULL AS address,
            NULL AS balance_raw,
            NULL AS balance_native,
            NULL AS price,
            NULL AS balance,
            NULL AS chain,
            NULL AS unique_id
        WHERE 1=0
    {% endif %}
)

-- =====================
-- NEW OR CHANGED BALANCES FROM SOURCE
-- =====================
, new_changed_balances AS (
    SELECT
        ab.address,
        ab.contract_address,
        block_timestamp,
        amount_unadj AS balance_raw,        -- Solana balances already decimals-adjusted
        amount AS balance_native
    FROM {{ ref("fact_solana_address_balances_by_token") }} ab
    INNER JOIN {{ ref("xstocks_tokens") }} stocks 
        ON LOWER(ab.contract_address) = LOWER(stocks.address)
    {% if is_incremental() %}
        WHERE DATE(block_timestamp) >= (
            SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }}
        )
    {% endif %}
)

-- =====================
-- FILTER VALID BLOCK TIMESTAMPS
-- =====================
, new_address_balances AS (
    SELECT
        address,
        contract_address,
        block_timestamp,
        balance_raw,
        balance_native
    FROM new_changed_balances
    WHERE block_timestamp < TO_DATE(SYSDATE())
)

-- =====================
-- REMOVE DUPLICATES / TAKE LATEST PER DAY
-- =====================
, new_heal_balance_table AS (
    SELECT
        block_timestamp,
        contract_address,
        address,
        balance_raw,
        balance_native
    FROM new_address_balances
)

, balances AS (
    SELECT
        block_timestamp::DATE AS date,
        contract_address,
        address,
        balance_raw,
        balance_native
    FROM (
        SELECT
            block_timestamp,
            contract_address,
            address,
            balance_raw,
            balance_native,
            ROW_NUMBER() OVER (
                PARTITION BY block_timestamp::DATE, contract_address, address 
                ORDER BY block_timestamp DESC
            ) AS rn
        FROM new_heal_balance_table
    )
    WHERE rn = 1
)

-- =====================
-- BUILD DATE SPINE PER ADDRESS-CONTRACT
-- =====================
, date_range AS (
    SELECT
        MIN(block_timestamp)::DATE AS date,
        contract_address,
        address
    FROM new_heal_balance_table
    GROUP BY contract_address, address

    UNION ALL

    SELECT
        DATEADD(DAY, 1, date) AS date,
        contract_address,
        address
    FROM date_range
    WHERE date < DATEADD(DAY, -1, TO_DATE(SYSDATE()))
)

-- =====================
-- APPLY FORWARD-FILL BALANCES
-- =====================
, historical_supply_by_address_balances AS (
    SELECT
        dr.date,
        dr.address,
        dr.contract_address,
        COALESCE(
            b.balance_raw,
            LAST_VALUE(b.balance_raw IGNORE NULLS) OVER (
                PARTITION BY dr.contract_address, dr.address
                ORDER BY dr.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            )
        ) AS balance_raw,
        COALESCE(
            b.balance_native,
            LAST_VALUE(b.balance_native IGNORE NULLS) OVER (
                PARTITION BY dr.contract_address, dr.address
                ORDER BY dr.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            )
        ) AS balance_native
    FROM date_range dr
    LEFT JOIN balances b 
        USING (date, contract_address, address)
)

-- =====================
-- ADD PRICES
-- =====================
, prices AS (
    SELECT 
        hour::DATE AS date,
        token_address AS contract_address,
        symbol,
        AVG(price) AS price
    FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }} p
    WHERE token_address IN (
        SELECT address FROM {{ ref("xstocks_tokens") }}
    )
    GROUP BY 1, 2, 3
)

-- =====================
-- FINAL JOIN AND OUTPUT
-- =====================
, address_balances_with_prices AS (
    SELECT
        h.date,
        h.contract_address,
        p.symbol,
        h.address,
        p.price,
        h.balance_raw,
        h.balance_native,
        h.balance_native * p.price AS balance,
        'solana' AS chain,
        h.date || '-' || h.address || '-' || h.contract_address AS unique_id
    FROM historical_supply_by_address_balances h
    LEFT JOIN prices p 
        USING (date, contract_address)
)

SELECT
    date,
    contract_address,
    symbol AS token,
    address,
    balance_raw,
    balance_native,
    price,
    balance,
    chain,
    unique_id
FROM address_balances_with_prices