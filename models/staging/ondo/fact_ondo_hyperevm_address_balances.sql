{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="unique_id",
        on_schema_change="append_new_columns",
        snowflake_warehouse="ONDO",
    )
}}

-- HyperEVM address balances for the Ondo GM token universe.
-- Mirrors fact_ondo_bsc_address_balances. Source: fact_hyperevm_address_balances
-- already exposes balance_native at decimal-adjusted units. All Ondo GM
-- HyperEVM deployments use 18 decimals (standard EVM).
--
-- Price source: fact_ondo_gm_market_data (the canonical Ondo-tracked stock
-- price keyed by symbol), since HyperEVM doesn't have a Flipside-style
-- per-token price feed and TVL ultimately wants the underlying equity price
-- anyway.

WITH
    new_changed_balances AS (
        SELECT
            ab.block_timestamp
            , ab.contract_address
            , ta.token
            , ab.address
            , ab.balance_raw
            , ab.balance_native
        FROM {{ ref("fact_hyperevm_address_balances") }} ab
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON LOWER(ab.contract_address) = LOWER(ta.token_address)
        WHERE ta.chain = 'hyperevm'
        {% if is_incremental() %}
            AND DATE(ab.block_timestamp) >= (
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

    {% if is_incremental() %}
    -- Within the 3-day overlap window, {{ this }} and deduped_balances both
    -- carry rows for the same (date, contract_address, address). UNION ALL
    -- alone yields duplicates; a per-branch QUALIFY doesn't help because it
    -- only de-dupes WITHIN one branch. Wrap the union and pick the new-data
    -- row (source_priority=0) over the historical {{ this }} row, so any
    -- retroactive correction in the upstream propagates correctly.
    , combined_balances AS (
        SELECT date, contract_address, token, address, balance_raw, balance_native
        FROM (
            SELECT
                date, contract_address, token, address, balance_raw, balance_native
                , 1 AS source_priority                                        -- historical (lower precedence)
            FROM {{ this }}
            WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})

            UNION ALL

            SELECT
                date, contract_address, token, address, balance_raw, balance_native
                , 0 AS source_priority                                        -- new run (higher precedence)
            FROM deduped_balances
        )
        QUALIFY ROW_NUMBER() OVER (
            PARTITION BY date, contract_address, address
            ORDER BY source_priority ASC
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
        WHERE ds.date BETWEEN (SELECT MIN(date) FROM combined_balances)
                          AND DATEADD('day', -1, to_date(sysdate()))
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
            DATE(timestamp) AS date
            , LOWER(symbol) AS symbol_lower
            , AVG(price) AS price
        FROM {{ ref("fact_ondo_gm_market_data") }}
        GROUP BY 1, 2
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
            , 'hyperevm' AS chain
            , b.date || '-' || b.address || '-' || b.contract_address AS unique_id
        FROM backfilled_balances b
        LEFT JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON LOWER(b.contract_address) = LOWER(ta.token_address)
           AND ta.chain = 'hyperevm'
        LEFT JOIN prices p
            ON p.date = b.date
           AND p.symbol_lower = LOWER(ta.token)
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
