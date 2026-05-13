{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="STANDARD_8D737A18",
        unique_key=["date_day", "chain_name", "chain_id", "exchange_name", "symbol_in", "symbol_out"]
    )
}}

WITH all_dex AS (

    {# ── Base (Flipside) ───────────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'base' AS chain,
        platform AS dex,
        symbol_in,
        symbol_out,
        SUM(amount_in_usd) AS volume_in_usd,
        SUM(amount_out_usd) AS volume_out_usd,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        SUM(amount_in) AS amount_in_native,
        SUM(amount_out) AS amount_out_native,
        COUNT(DISTINCT tx_hash) AS trades,
        COUNT(*) AS swaps
    FROM {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        origin_from_address NOT IN ('0xf14149bde6f7e2573f38aceda6220d7dfff66592')
        AND (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4, 5
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Ethereum (Flipside) ───────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'ethereum' AS chain,
        platform AS dex,
        symbol_in,
        symbol_out,
        SUM(amount_in_usd) AS volume_in_usd,
        SUM(amount_out_usd) AS volume_out_usd,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        SUM(amount_in) AS amount_in_native,
        SUM(amount_out) AS amount_out_native,
        COUNT(DISTINCT tx_hash) AS trades,
        COUNT(*) AS swaps
    FROM {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4, 5
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Arbitrum (Flipside) ───────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'arbitrum' AS chain,
        platform AS dex,
        symbol_in,
        symbol_out,
        SUM(amount_in_usd) AS volume_in_usd,
        SUM(amount_out_usd) AS volume_out_usd,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        SUM(amount_in) AS amount_in_native,
        SUM(amount_out) AS amount_out_native,
        COUNT(DISTINCT tx_hash) AS trades,
        COUNT(*) AS swaps
    FROM {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4, 5
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── BSC (Flipside) ────────────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'bsc' AS chain,
        platform AS dex,
        symbol_in,
        symbol_out,
        SUM(amount_in_usd) AS volume_in_usd,
        SUM(amount_out_usd) AS volume_out_usd,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        SUM(amount_in) AS amount_in_native,
        SUM(amount_out) AS amount_out_native,
        COUNT(DISTINCT tx_hash) AS trades,
        COUNT(*) AS swaps
    FROM {{ source('BSC_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4, 5
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Solana (Flipside) ─────────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'solana' AS chain,
        swap_program AS dex,
        UPPER(swap_from_symbol) AS symbol_in,
        UPPER(swap_to_symbol) AS symbol_out,
        SUM(swap_from_amount_usd) AS volume_in_usd,
        SUM(swap_to_amount_usd) AS volume_out_usd,
        SUM(COALESCE(swap_from_amount_usd, swap_to_amount_usd)) AS volume,
        SUM(swap_from_amount) AS amount_in_native,
        SUM(swap_to_amount) AS amount_out_native,
        COUNT(DISTINCT tx_id) AS trades,
        COUNT(*) AS swaps
    FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        swap_program NOT IN ('pumpswap', 'pump.fun')
        AND (
            swap_from_amount_usd IS NULL
            OR swap_to_amount_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4, 5
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Solana / Pumpswap (Artemis ref) ───────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'solana' AS chain,
        'pumpswap' AS dex,
        UPPER(swap_from_symbol) AS symbol_in,
        UPPER(swap_to_symbol) AS symbol_out,
        SUM(swap_from_amount_usd) AS volume_in_usd,
        SUM(swap_to_amount_usd) AS volume_out_usd,
        SUM(COALESCE(swap_from_amount_usd, swap_to_amount_usd)) AS volume,
        SUM(swap_from_amount) AS amount_in_native,
        SUM(swap_to_amount) AS amount_out_native,
        COUNT(DISTINCT tx_id) AS trades,
        COUNT(*) AS swaps
    FROM {{ ref('fact_pumpswap_trades') }}
    WHERE
        fee < 100
        AND (
            swap_from_amount_usd IS NULL
            OR swap_to_amount_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4, 5
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Solana / Pump.fun (Artemis ref) ───────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'solana' AS chain,
        'pump.fun' AS dex,
        UPPER(swap_from_symbol) AS symbol_in,
        UPPER(swap_to_symbol) AS symbol_out,
        SUM(swap_from_amount_usd) AS volume_in_usd,
        SUM(swap_to_amount_usd) AS volume_out_usd,
        SUM(COALESCE(swap_from_amount_usd, swap_to_amount_usd)) AS volume,
        SUM(swap_from_amount) AS amount_in_native,
        SUM(swap_to_amount) AS amount_out_native,
        COUNT(DISTINCT tx_id) AS trades,
        COUNT(*) AS swaps
    FROM {{ ref('fact_pumpfun_trades_full_history') }}
    WHERE
        (
            swap_from_amount_usd IS NULL
            OR swap_to_amount_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4, 5
    HAVING volume IS NOT NULL
)

SELECT
    date_day,
    chain AS chain_name,
    CASE
        WHEN chain = 'ethereum' THEN 1
        WHEN chain = 'bsc' THEN 56
        WHEN chain = 'base' THEN 8453
        WHEN chain = 'arbitrum' THEN 42161
        WHEN chain = 'solana' THEN 900
    END AS chain_id,
    dex AS exchange_name,
    symbol_in,
    symbol_out,
    CASE
        WHEN symbol_in IS NULL OR symbol_out IS NULL THEN NULL
        ELSE LEAST(symbol_in, symbol_out) || '-' || GREATEST(symbol_in, symbol_out)
    END AS pair,
    volume_in_usd,
    volume_out_usd,
    volume AS volume_usd,
    amount_in_native,
    amount_out_native,
    trades,
    swaps
FROM all_dex
WHERE volume < 10000000000
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY date_day, chain_name, chain_id, exchange_name, symbol_in, symbol_out
    ORDER BY volume DESC
) = 1
