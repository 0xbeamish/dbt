{{ 
    config(
        materialized = "incremental",
        incremental_strategy = "merge",
        unique_key = "unique_id",
        on_schema_change = "append_new_columns",
        snowflake_warehouse = "ONDO",
    ) 
}}

WITH
    new_changed_balances AS (
        SELECT
            ab. block_timestamp
            , ab.contract_address
            , ta.token
            , ab.address
            , ab.balance_token AS balance_raw
            , ab.balance_token / POW(10, 18) AS balance_native    
        FROM {{ ref("fact_bsc_address_balances_by_token") }} ab
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON LOWER(ab.contract_address) = LOWER(ta.token_address)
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
        FROM {{ source("BSC_FLIPSIDE_PRICE", "ez_prices_hourly") }}
        WHERE token_address IN (SELECT token_address FROM {{ ref("dim_ondo_token_addresses") }})
        GROUP BY 1, 2, 3
    )

    , balances_with_prices AS (
        SELECT
            b.date
            , b.contract_address
            , ta.token
            , b.address
            , p.price
            , b.balance_raw
            , b.balance_native
            , b.balance_native * p.price AS balance
            , 'bsc' AS chain
            , b.date || '-' || b.address || '-' || b.contract_address AS unique_id
        FROM backfilled_balances b
        LEFT JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON LOWER(b.contract_address) = LOWER(ta.token_address)
        LEFT JOIN prices p
            ON p.date = b.date AND LOWER(p.contract_address) = LOWER(b.contract_address)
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