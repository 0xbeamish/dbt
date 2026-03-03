{{
    config(
        materialized="table",
        snowflake_warehouse="ETHEREUM"
    )
}}

/*
IMPORTANT: RPC Extraction Cutover Date
================================================================================
HARDCODED CUTOFF DATE: 2026-03-02 (LAST DATE TO USE DEFILLAMA DATA)

- DefiLlama data: Up to and including 2026-03-02
- RPC extraction: 2026-03-03 onwards

NOTE: RPC data existed in the landing table for 2026-01-24 through 2026-03-02,
but was not usable due to schema provisioning issues. That data is excluded
by both this model and raw_justlend_tron_rpc_data.sql — DeFiLlama backfills
this date range instead.

DO NOT modify this date without:
1. Verifying no data gaps between sources
2. Confirming RPC extraction is running successfully
3. Updating this comment block AND the corresponding filter in raw_justlend_tron_rpc_data.sql
================================================================================
*/

WITH raw_defillama_data AS (
    SELECT
        SOURCE_JSON,
        EXTRACTION_DATE,
        SOURCE_URL
    FROM {{ source('PROD_LANDING', 'backfill_justlend_from_defillama') }}
    WHERE EXTRACTION_DATE = (SELECT MAX(EXTRACTION_DATE) FROM {{ source('PROD_LANDING', 'backfill_justlend_from_defillama') }})
),

parsed_defillama AS (
    SELECT
        TO_DATE((record.value:date::int/1000)::TIMESTAMP::date) AS date,
        record.value:token_symbol::VARCHAR AS token_symbol,
        record.value:tvl_usd::FLOAT AS supply_usd,
        record.value:borrowed_usd::FLOAT AS borrows_usd,
        record.value:data_source::VARCHAR AS data_source,
        EXTRACTION_DATE
    FROM raw_defillama_data,
    LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON)) record
    WHERE record.value IS NOT NULL
),

-- Deduplicate: keep only the most recent extraction per date/token
deduplicated AS (
    SELECT
        date,
        token_symbol,
        supply_usd,
        borrows_usd,
        data_source
    FROM parsed_defillama
    WHERE date IS NOT NULL
    -- EXPLICIT CUTOFF: Only use DefiLlama data up to and including 2026-03-02
    AND date <= '2026-03-02'::DATE
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, token_symbol ORDER BY EXTRACTION_DATE DESC) = 1
)

SELECT
    date,
    'tron' AS chain,
    'justlend' AS protocol,
    token_symbol AS underlying_token,
    NULL AS underlying_token_price,
    NULL AS stable_borrows,
    NULL AS variable_borrows,
    NULL AS borrows,  -- DefiLlama doesn't provide nominal amounts
    borrows_usd,
    NULL AS supply,  -- DefiLlama doesn't provide nominal amounts
    supply_usd,
    data_source
FROM deduplicated
