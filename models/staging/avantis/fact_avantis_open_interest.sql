{{
    config(
        materialized='table',
        snowflake_warehouse='AVANTIS',
    )
}}


SELECT
  TO_DATE(f.value:date::string)                                   AS date,
  TRY_TO_NUMBER(f.value:"total_ratio"::string)                    AS open_interest
FROM landing_database.prod_landing.raw_avantis_open_interest t,
     LATERAL FLATTEN(input => PARSE_JSON(t.source_json)) AS f
WHERE t.extraction_date = (
  SELECT MAX(extraction_date)
  FROM landing_database.prod_landing.raw_avantis_open_interest
)
ORDER BY 1