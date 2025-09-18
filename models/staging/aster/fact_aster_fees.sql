{{
    config(
        materialized="table",
        snowflake_warehouse="ASTER"
    )
}}

SELECT
  EXTRACTION_DATE AS date,
  TO_DOUBLE(PARSE_JSON(SOURCE_JSON)[0]:"alpFeeVOFor24Hour":"fee")     AS fee_24h,
  TO_DOUBLE(PARSE_JSON(SOURCE_JSON)[0]:"alpFeeVOFor24Hour":"revenue") AS revenue_24h
FROM {{ source("PROD_LANDING", "raw_aster_perp_fees_and_rev") }}