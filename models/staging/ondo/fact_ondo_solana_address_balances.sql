{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="unique_id",
        on_schema_change="append_new_columns",
        snowflake_warehouse="ONDO",
        cluster_by=["contract_address", "date"],
    )
}}

-- Solana address balances for the Ondo GM token universe.
--
-- Derived from fact_ondo_solana_token_transfers (which is itself a tiny,
-- contract-pre-filtered slice of SOLANA_FLIPSIDE FACT_TRANSFERS). We don't
-- use fact_solana_address_balances_by_token because it's clustered on
-- address_prefix, so contract-scoped queries full-scan the entire SPL
-- balance history (~10 TB on Solana). Cumulative-sum-over-transfers is the
-- right shape when the universe is small (265 mints).
--
-- Output mirrors fact_ondo_bsc_address_balances and
-- fact_ondo_ethereum_address_balances: per-day, per-token, per-address
-- balance snapshot with carry-forward.
--
-- INCREMENTAL READ NOTE: `flows` reads the full upstream transfer history
-- every run, not just the 3-day window — cumulative-sum semantics require
-- it (balance_native at date D depends on every prior in/out). This is OK
-- because fact_ondo_solana_token_transfers is contract-pre-filtered to
-- the 265 Ondo mints (~600k rows today, ~mid-7-figures projected over a
-- year). The contract-clustered upstream and the small absolute size keep
-- this scan bounded. If/when the table crosses ~50 M rows, restructure to
-- carry the prior-day balance from {{ this }} forward instead of
-- re-deriving the cumulative.

WITH
    flows AS (
        SELECT
            block_date AS date
            , mint     AS contract_address
            , to_address AS address
            , SUM(amount) AS delta
        FROM {{ ref("fact_ondo_solana_token_transfers") }}
        WHERE to_address IS NOT NULL
          AND to_address <> ''
        GROUP BY 1, 2, 3

        UNION ALL

        SELECT
            block_date AS date
            , mint     AS contract_address
            , from_address AS address
            , -1 * SUM(amount) AS delta
        FROM {{ ref("fact_ondo_solana_token_transfers") }}
        WHERE from_address IS NOT NULL
          AND from_address <> ''
        GROUP BY 1, 2, 3
    )

    , daily_net_flows AS (
        SELECT
            date
            , contract_address
            , address
            , SUM(delta) AS net_flow_native
        FROM flows
        GROUP BY 1, 2, 3
    )

    , address_contract_pairs AS (
        SELECT DISTINCT contract_address, address FROM daily_net_flows
    )

    , date_address_spine AS (
        SELECT ds.date, ac.contract_address, ac.address
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN address_contract_pairs ac
        WHERE ds.date BETWEEN (SELECT MIN(date) FROM daily_net_flows)
                          AND DATEADD('day', -1, to_date(sysdate()))
    )

    , cumulative_balances AS (
        SELECT
            ds.date
            , ds.contract_address
            , ds.address
            , SUM(COALESCE(dnf.net_flow_native, 0)) OVER (
                PARTITION BY ds.contract_address, ds.address
                ORDER BY ds.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS balance_native
        FROM date_address_spine ds
        LEFT JOIN daily_net_flows dnf
            USING (date, contract_address, address)
    )

    , balances_with_meta AS (
        SELECT
            c.date
            , c.contract_address
            , ta.token
            , c.address
            , c.balance_native * POW(10, 9) AS balance_raw    -- Solana SPL std 9 dp
            , c.balance_native
            , p.price
            , c.balance_native * p.price AS balance
            , 'solana' AS chain
            , c.date || '-' || c.address || '-' || c.contract_address AS unique_id
        FROM cumulative_balances c
        LEFT JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON c.contract_address = ta.token_address           -- case-sensitive
           AND ta.chain = 'solana'
        LEFT JOIN (
            SELECT
                DATE(timestamp) AS date
                , LOWER(symbol) AS symbol_lower
                , AVG(price) AS price
            FROM {{ ref("fact_ondo_gm_market_data") }}
            GROUP BY 1, 2
        ) p
            ON p.date = c.date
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
FROM balances_with_meta
{% if is_incremental() %}
WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
