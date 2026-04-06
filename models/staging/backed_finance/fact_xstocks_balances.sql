{{ 
    config(
        materialized = "incremental",
        incremental_strategy = "merge",
        unique_key = "unique_id",
        on_schema_change = "append_new_columns",
        snowflake_warehouse = "BACKED_FINANCE",
    ) 
}}

WITH
    xstocks_token_addresses AS (
        SELECT address, symbol
        FROM {{ ref("xstocks_tokens") }}
    ),

    new_changed_balances AS (
        SELECT
            block_timestamp
            , ab.contract_address
            , stocks.symbol AS token
            , ab.address
            , amount_unadj AS balance_raw
            , amount AS balance_native
        FROM {{ ref("fact_solana_address_balances_by_token") }} ab
        INNER JOIN xstocks_token_addresses stocks
            ON ab.contract_address = stocks.address
        {% if is_incremental() %}
            WHERE DATE(block_timestamp) >= (
                SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }}
            )
        {% endif %}
    )

    , deduped_balances AS (
        SELECT
            DATE(block_timestamp) AS date
            , contract_address
            , token
            , address
            , balance_raw
            , balance_native
        FROM new_changed_balances
        QUALIFY ROW_NUMBER() OVER (
            PARTITION BY DATE(block_timestamp), contract_address, address
            ORDER BY block_timestamp DESC
        ) = 1
    )

    -- UNION with previous table and re-dedupe so we keep latest per day per address
    {% if is_incremental() %}
    , combined_balances AS (
        SELECT
            date
            , contract_address
            , token
            , address
            , balance_raw
            , balance_native
        FROM {{ this }}
        WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})

        UNION ALL

        SELECT
            date
            , contract_address
            , token
            , address
            , balance_raw
            , balance_native
        FROM deduped_balances
        QUALIFY ROW_NUMBER() OVER (
            PARTITION BY date, contract_address, address
            ORDER BY date DESC
        ) = 1
    )
    {% else %}
    , combined_balances AS (
        SELECT * FROM deduped_balances
    )
    {% endif %}

    , address_contract_pairs AS (
        SELECT DISTINCT
            contract_address
            , address
        FROM combined_balances
    )

    , date_address_spine AS (
        SELECT
            ds.date
            , ac.contract_address
            , ac.address
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN address_contract_pairs ac
        WHERE ds.date BETWEEN (SELECT MIN(date) FROM combined_balances) AND DATEADD('day', -1, to_date(sysdate()))
    )

    , backfilled_balances AS (
        SELECT
            ds.date
            , ds.contract_address
            , ds.address
            , LAST_VALUE(cb.balance_raw IGNORE NULLS) OVER (
                PARTITION BY ds.contract_address, ds.address
                ORDER BY ds.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS balance_raw
            , LAST_VALUE(cb.balance_native IGNORE NULLS) OVER (
                PARTITION BY ds.contract_address, ds.address
                ORDER BY ds.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS balance_native
        FROM date_address_spine ds
        LEFT JOIN combined_balances cb
            USING (date, contract_address, address)
    )

    , prices AS (
        SELECT
            DATE(hour) AS date
            , token_address AS contract_address
            , symbol
            , AVG(price) AS price
        FROM {{ source("SOLANA_FLIPSIDE_PRICE", "ez_prices_hourly") }}
        WHERE token_address IN (SELECT address FROM xstocks_token_addresses)
        {% if is_incremental() %}
            AND DATE(hour) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
        GROUP BY 1, 2, 3
    )

    , balances_with_prices AS (
        SELECT
            b.date
            , b.contract_address
            , s.symbol AS token
            , b.address
            , p.price
            , b.balance_raw
            , b.balance_native
            , b.balance_native * p.price AS balance
            , 'solana' AS chain
            , b.date || '-' || b.address || '-' || b.contract_address AS unique_id
        FROM backfilled_balances b
        LEFT JOIN xstocks_token_addresses s
            ON b.contract_address = s.address
        LEFT JOIN prices p
            USING (date, contract_address)
    )

SELECT
    date
    , contract_address
    , token
    , address
    , balance_raw
    , balance_native
    , price
    , balance
    , chain
    , unique_id
FROM balances_with_prices
QUALIFY ROW_NUMBER() OVER (PARTITION BY unique_id ORDER BY date DESC) = 1