{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_category",
        tags=["ez_metrics"],
    )
}}

WITH base AS (
  SELECT 
    date,
    OBJECT_CONSTRUCT(
      'protocol', protocol_fees,
      'lp',       lp_fees,
      'partner',  partner_fees,
      'referral', referral_fees,
      'trading',  trading_fees
    ) AS fee_obj
  FROM {{ ref('fact_meteora_metrics') }}
)
SELECT
  date,
  f.key::string   AS category,
  SUM(f.value)::float AS fees
FROM base, LATERAL FLATTEN(input => fee_obj) f
WHERE f.value IS NOT NULL
GROUP BY 1, 2
ORDER BY 1, 2
