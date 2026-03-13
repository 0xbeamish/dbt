{{
    config(
        materialized="table",
        snowflake_warehouse="JUSTLEND"
    )
}}

/*
IMPORTANT: RPC Extraction Cutover Date
================================================================================
HARDCODED CUTOFF DATE: 2026-03-02 (LAST DATE TO USE DEFILLAMA DATA)

- DefiLlama data: Up to and including 2026-03-02
- RPC extraction: 2026-03-03 onwards (AFTER 2026-03-02)

NOTE: RPC data existed in the landing table for 2026-01-24 through 2026-03-02,
but was not usable due to schema provisioning issues. That data is excluded
by this model — DeFiLlama backfills this date range instead via
raw_justlend_defillama_backfill.sql.

DO NOT modify this date without:
1. Verifying no data gaps between sources
2. Confirming RPC extraction is running successfully
3. Updating this comment block AND the corresponding filter in raw_justlend_defillama_backfill.sql
================================================================================
*/

WITH raw_rpc_data AS (
    SELECT
        SOURCE_JSON,
        EXTRACTION_DATE,
        SOURCE_URL,
        PARTITION_DATE
    FROM {{ source('PROD_LANDING', 'raw_justlend_lending_tron') }}
    -- EXPLICIT CUTOFF: Only use RPC data AFTER 2026-03-02 (i.e., 2026-03-03 onwards)
    WHERE TO_DATE(PARTITION_DATE) > '2026-03-02'::DATE
),

max_extraction_per_date AS (
    SELECT
        PARTITION_DATE,
        MAX(EXTRACTION_DATE) AS extraction_date
    FROM raw_rpc_data
    GROUP BY PARTITION_DATE
),

parsed_rpc AS (
    SELECT
        TO_DATE(raw.PARTITION_DATE) AS date,
        market_data.value:day::VARCHAR AS day,
        market_data.value:category::VARCHAR AS category,
        market_data.value:chain::VARCHAR AS chain,
        market_data.value:app::VARCHAR AS app,
        market_data.value:underlying_token_address::VARCHAR AS underlying_token,
        market_data.value:underlying_price::FLOAT AS underlying_token_price,
        NULL AS stable_borrows,
        NULL AS variable_borrows,
        market_data.value:underlying_borrows::FLOAT AS borrows,
        NULL AS borrows_usd,  -- Will be calculated later
        market_data.value:underlying_supply::FLOAT AS supply,
        NULL AS supply_usd,  -- Will be calculated later
        raw.EXTRACTION_DATE
    FROM raw_rpc_data raw,
    LATERAL FLATTEN(input => PARSE_JSON(raw.SOURCE_JSON)) market_data
    WHERE market_data.value IS NOT NULL
),

-- Deduplicate: keep only the most recent extraction per date/token
deduplicated AS (
    SELECT
        date,
        day,
        category,
        chain,
        app,
        underlying_token,
        underlying_token_price,
        stable_borrows,
        variable_borrows,
        borrows,
        borrows_usd,
        supply,
        supply_usd
    FROM parsed_rpc
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, underlying_token ORDER BY EXTRACTION_DATE DESC) = 1
),

-- Convert hex addresses to base58 using UDF
with_base58 AS (
    SELECT
        *,
        hex_to_tron_base58_address(underlying_token) as base58_address
    FROM deduplicated
),

-- Join with CoinGecko token map to get coingecko_id and symbol
with_coingecko_id AS (
    SELECT
        d.*,
        CASE
            -- Native TRX token
            WHEN d.underlying_token = 'native_token' THEN 'tron'
            -- Map via base58 address
            ELSE cg.coingecko_token_id
        END as coingecko_id,
        CASE
            WHEN d.underlying_token = 'native_token' THEN 'TRX'
            ELSE UPPER(cg.symbol)
        END as token_symbol
    FROM with_base58 d
    LEFT JOIN {{ ref('dim_coingecko_token_map') }} cg
        ON LOWER(d.base58_address) = LOWER(cg.contract_address)
        AND cg.chain = 'tron'
),

-- Join with CoinGecko prices
with_prices AS (
    SELECT
        d.*,
        p.shifted_token_price_usd as coingecko_price
    FROM with_coingecko_id d
    LEFT JOIN {{ ref('fact_coingecko_token_date_adjusted_gold') }} p
        ON d.coingecko_id = p.coingecko_id
        AND d.date = p.date
),

-- Calculate USD values
final AS (
    SELECT
        date,
        day,
        category,
        chain,
        app,
        COALESCE(token_symbol, underlying_token) as underlying_token,
        -- Use extracted price if available, otherwise CoinGecko price
        COALESCE(underlying_token_price, coingecko_price) as underlying_token_price,
        stable_borrows,
        variable_borrows,
        borrows,
        -- Calculate USD values using price
        borrows * COALESCE(underlying_token_price, coingecko_price, 0) as borrows_usd,
        supply,
        supply * COALESCE(underlying_token_price, coingecko_price, 0) as supply_usd
    FROM with_prices
)

SELECT * FROM final
WHERE date > '2026-03-02' -- Filtering out some bad extractions + RPC extraction starts 2026-03-03