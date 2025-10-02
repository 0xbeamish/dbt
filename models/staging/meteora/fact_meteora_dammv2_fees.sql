{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}

WITH latest AS (
    SELECT
        extraction_date,
        source_json
    FROM {{ source("PROD_LANDING", "raw_meteora_dammv2_fees") }}
    QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
flattened AS (
    SELECT
        TRY_TO_DATE(
            REPLACE(f.value:"date"::string, ' UTC', ''), 
            'YYYY-MM-DD HH24:MI:SS.FF3'
        ) AS date,        
        TRY_TO_NUMBER(f.value:"lp_fee_usd"::string)                AS lp_fee_usd,
        TRY_TO_NUMBER(f.value:"partner_fee_usd"::string)           AS partner_fee_usd,
        TRY_TO_NUMBER(f.value:"protocol_fee_usd"::string)          AS protocol_fee_usd,
        TRY_TO_NUMBER(f.value:"referral_fee_usd"::string)          AS referral_fee_usd,
        TRY_TO_NUMBER(f.value:"total_fee_usd"::string)             AS total_fee_usd,
        TRY_TO_NUMBER(f.value:"avg_token_price"::string)           AS avg_token_price,
        TRY_TO_NUMBER(f.value:"avg_fee_ratio"::string)             AS avg_fee_ratio,
        TRY_TO_NUMBER(f.value:"swap_count"::string)                AS swap_count,
        TRY_TO_NUMBER(f.value:"mode_0_swaps"::string)              AS mode_0_swaps,
        TRY_TO_NUMBER(f.value:"mode_1_swaps"::string)              AS mode_1_swaps,
        TRY_TO_NUMBER(f.value:"median_total_fee_usd"::string)      AS median_total_fee_usd,
        TRY_TO_NUMBER(f.value:"max_total_fee_usd"::string)         AS max_total_fee_usd,
        TRY_TO_NUMBER(f.value:"avg_decimals"::string)              AS avg_decimals
    FROM latest l,
         LATERAL FLATTEN(input => PARSE_JSON(l.source_json)) f
)
SELECT *
FROM flattened
where date >= '2025-06-01'
ORDER BY date
