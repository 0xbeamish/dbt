{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "chain", "token"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="ONDO"
    )
}}

-- Mints/burns per (date, chain, token) for the Ondo GM universe.
--
-- INCREMENTAL NOTE — cumulative window must see full history.
-- net_shares_tokenized is SUM(net_supply_change_native) OVER
-- (PARTITION BY chain, token ORDER BY date). If we filtered to recent dates
-- only, the window would reset to 0 for the new slice. So:
--   1. Aggregate raw mints/burns from sources, filtered to recent dates if
--      incremental (cheap scan).
--   2. UNION with the historical per-(date,chain,token) aggregate from
--      {{ this }} to reconstruct the full timeline.
--   3. Compute the cumulative window over the full timeline.
--   4. QUALIFY back down to recent dates so MERGE only touches what changed.

WITH
    -- Step 1: aggregate new mints/burns from sources
    new_mints_burns AS (
        SELECT
            DATE(block_timestamp) as date
            , 'ethereum' as chain
            , ta.token
            , SUM (
                CASE WHEN LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000') THEN amount ELSE 0 END
            ) AS mints_native
            , SUM (
                CASE WHEN LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000') THEN amount ELSE 0 END
            ) AS burns_native
        FROM {{ ref("fact_ethereum_token_transfers") }} tt
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON LOWER(tt.contract_address) = LOWER(ta.token_address)
        WHERE ta.chain = 'ethereum'
            AND NOT ta.t_prefixed
            {% if is_incremental() %}
                AND DATE(tt.block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
            {% endif %}
        GROUP BY 1, 2, 3

        UNION ALL

        SELECT
            DATE(block_timestamp) as date
            , 'bsc' as chain
            , ta.token
            , SUM (
                CASE WHEN LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000') THEN raw_amount / POW(10, 18) ELSE 0 END
            ) AS mints_native
            , SUM (
                CASE WHEN LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000') THEN raw_amount / POW(10, 18) ELSE 0 END
            ) AS burns_native
        FROM {{ source("BSC_FLIPSIDE", "ez_token_transfers") }} tt
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON LOWER(tt.contract_address) = LOWER(ta.token_address)
        WHERE ta.chain = 'bsc'
            AND NOT ta.t_prefixed
            {% if is_incremental() %}
                AND DATE(tt.block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
            {% endif %}
        GROUP BY 1, 2, 3

        UNION ALL

        SELECT
            DATE(block_timestamp) as date
            , 'hyperevm' as chain
            , ta.token
            , SUM (
                CASE WHEN LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000') THEN amount_raw / POW(10, 18) ELSE 0 END
            ) AS mints_native
            , SUM (
                CASE WHEN LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000') THEN amount_raw / POW(10, 18) ELSE 0 END
            ) AS burns_native
        FROM {{ ref("fact_hyperevm_token_transfers") }} tt
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON LOWER(tt.contract_address) = LOWER(ta.token_address)
        WHERE ta.chain = 'hyperevm'
            AND NOT ta.t_prefixed
            {% if is_incremental() %}
                AND DATE(tt.block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
            {% endif %}
        GROUP BY 1, 2, 3

        UNION ALL

        -- Solana mints/burns come from a dedicated SPL action stream, already
        -- aggregated per (date, chain, token) in fact_ondo_solana_mints_burns.
        SELECT
            date
            , chain
            , token
            , mints_native
            , burns_native
        FROM {{ ref("fact_ondo_solana_mints_burns") }}
        WHERE UPPER(token) NOT LIKE 'T-%'
        {% if is_incremental() %}
            AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    )

    -- Step 2: union with historical aggregate from {{ this }} so the
    -- cumulative window in Step 3 sees the full timeline.
    , all_mints_burns AS (
        SELECT date, chain, token, mints_native, burns_native FROM new_mints_burns
        {% if is_incremental() %}
            UNION ALL
            SELECT date, chain, token, mints_native, burns_native
            FROM {{ this }}
            WHERE date < (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    )

    , date_chain_token_spine AS (
        SELECT ds.date, ta.chain, ta.token
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN {{ ref("dim_ondo_token_addresses") }} ta
        WHERE NOT ta.t_prefixed
            AND ds.date >= (SELECT MIN(date) FROM all_mints_burns)
            AND ds.date <= TO_DATE(SYSDATE())
    )

    , final AS (
        SELECT
            dcs.date
            , dcs.chain
            , dcs.token
            , COALESCE(SUM(mb.mints_native), 0) as mints_native
            , COALESCE(SUM(mb.burns_native), 0) as burns_native
            , COALESCE(SUM(mb.mints_native), 0) - COALESCE(SUM(mb.burns_native), 0) as net_supply_change_native
        FROM date_chain_token_spine dcs
        LEFT JOIN all_mints_burns mb
            ON dcs.date = mb.date AND dcs.chain = mb.chain AND dcs.token = mb.token
        GROUP BY 1, 2, 3
    )

    -- Dedupe market_data to one row per (date, symbol). The source carries
    -- intra-day price ticks; without this pre-aggregation the LEFT JOIN below
    -- explodes the row count and (a) breaks the MERGE unique key and (b)
    -- mis-counts the cumulative window.
    , daily_price AS (
        SELECT
            DATE(timestamp) AS date
            , LOWER(symbol) AS symbol_lower
            , AVG(price) AS price
        FROM {{ ref("fact_ondo_gm_market_data") }}
        GROUP BY 1, 2
    )

-- Step 3: compute cumulative window over the full timeline.
-- Step 4: QUALIFY back down to recent dates for the merge (incremental only).
SELECT
    f.date
    , f.chain
    , f.token
    , f.mints_native
    , f.burns_native
    , f.net_supply_change_native
    , f.net_supply_change_native * gm.price AS net_supply_change
    , SUM(f.net_supply_change_native) OVER (PARTITION BY f.chain, f.token ORDER BY f.date) AS net_shares_tokenized
FROM final f
LEFT JOIN daily_price gm
    ON f.date = gm.date AND LOWER(f.token) = gm.symbol_lower
{% if is_incremental() %}
QUALIFY f.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
