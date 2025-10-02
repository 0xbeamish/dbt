{{
    config(
        materialized='table',
        snowflake_warehouse='APEX',
    )
}}

 SELECT
    TO_DATE(EXTRACTION_DATE) AS date,
    elem.value:"symbol"::string AS symbol,
    elem.value:"openInterest"::float * elem.value:"lastPrice"::float AS open_interest,
    elem.value:"fundingRate"::float AS funding_rate
FROM LANDING_DATABASE.prod_landing.raw_apex_omni_open_interest t,
LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) AS elem