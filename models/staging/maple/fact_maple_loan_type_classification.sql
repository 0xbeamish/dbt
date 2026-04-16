{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
    )
}}

WITH latest_extraction AS (
    SELECT MAX(extraction_date) AS max_date
    FROM {{ source('PROD_LANDING', 'raw_maple_open_term_loans') }}
),

raw_loans AS (
    SELECT
        extraction_date,
        PARSE_JSON(source_json) AS data
    FROM {{ source('PROD_LANDING', 'raw_maple_open_term_loans') }}
    WHERE extraction_date = (SELECT max_date FROM latest_extraction)
),

loans AS (
    SELECT
        raw.extraction_date::date AS date,
        f.value:id::string AS loan_id,
        f.value:fundingPool.id::string AS funding_pool_id,
        f.value:fundingPool.name::string AS funding_pool_name,
        f.value:liquidityAsset.symbol::string AS asset_symbol,
        f.value:liquidityAsset.decimals::int AS asset_decimals,
        f.value:principalOwed::float / POW(10, f.value:liquidityAsset.decimals::int) AS principal_owed,
        f.value:requestAmount::float / POW(10, f.value:liquidityAsset.decimals::int) AS request_amount,
        f.value:interestRate::float AS interest_rate,
        f.value:startDate::int AS start_date_epoch,
        TO_TIMESTAMP(f.value:startDate::int)::date AS start_date,
        f.value:state::string AS state,
        f.value:acmRatio::float AS acm_ratio,
        f.value:collateral::variant AS collateral_raw,
        f.value:loanMeta.type::string AS loan_meta_type,
        CASE
            WHEN f.value:loanMeta::variant IS NULL OR f.value:loanMeta.type::string IS NULL THEN 'external'
            ELSE f.value:loanMeta.type::string
        END AS loan_type
    FROM raw_loans raw,
        LATERAL FLATTEN(input => raw.data) AS f
)

SELECT * FROM loans
