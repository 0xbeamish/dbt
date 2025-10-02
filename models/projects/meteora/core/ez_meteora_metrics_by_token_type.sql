{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_token_type",
        tags=["ez_metrics"],
    )
}}
WITH volume AS (
    SELECT
        block_timestamp::date AS date,
        CASE 
            WHEN swap_from_mint IN (
                'So11111111111111111111111111111111111111112',
                'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
            ) THEN swap_to_mint
            ELSE swap_from_mint
        END AS mint_address,
        COUNT(DISTINCT swapper) AS unique_traders, 
        COUNT(DISTINCT tx_id) AS number_of_swaps,
        SUM(swap_from_amount_usd) AS amount_in_usd,
        SUM(swap_to_amount_usd) AS amount_out_usd,
        COUNT(DISTINCT CONCAT(swap_to_symbol, '-', swap_from_symbol)) AS pairs_traded,
        SUM(COALESCE(swap_to_amount_usd, swap_from_amount_usd)) AS trading_volume 
    FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE program_id IN (
        'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN',
        'Eo7WjKq67rjJQSZxS6z3YkapzY3eMj6Xy8X5EQVn5UaB',
        'LBUZKhRxPF3XUpBCjp4YzTKgLccjZhTSDM9YuVaPwxo'
    )
    AND (swap_from_mint != '8twuNzMszqWeFbDErwtf4gw13E6MUS4Hsdx5mi3aqXAM' AND swap_to_mint != '8twuNzMszqWeFbDErwtf4gw13E6MUS4Hsdx5mi3aqXAM') --filter out SB token swaps, as Solana flipside source has bad pricing data for this token
    GROUP BY 1, 2
),
coins_minted AS (
    SELECT
        coins_minted_address AS mint_address
    FROM {{ ref("fact_meteora_dbc_coins_minted") }}
    GROUP BY 1
)
SELECT 
    v.date,
    CASE 
        WHEN cm.mint_address IS NOT NULL THEN 'DBC'
        ELSE 'Other'
    END AS token_type,
    SUM(v.trading_volume) AS volume
FROM volume v
LEFT JOIN coins_minted cm
    ON cm.mint_address = v.mint_address
GROUP BY 1, 2
ORDER BY 1, 2