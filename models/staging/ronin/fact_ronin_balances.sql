{{
    config(
        materialized="table",
        snowflake_warehouse="RONIN",
    )
}}


WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source("PROD_LANDING", "raw_ronin_balances") }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:date::string, ' ', 1)) AS date,
        f.value:treasury::NUMBER AS treasury_balance,
        f.value:community_incentives::NUMBER AS community_incentives,
        f.value:ecosystem_funds::NUMBER AS ecosystem_funds,
        f.value:rewards::NUMBER AS rewards,
        f.value:sky_mavis::NUMBER AS sky_mavis
    FROM {{ source("PROD_LANDING", "raw_ronin_balances") }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.treasury_balance,
    f.community_incentives,
    f.ecosystem_funds,
    f.rewards,
    f.sky_mavis
FROM flattened_json f