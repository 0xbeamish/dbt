{{config(materialized="table", snowflake_warehouse='Humidifi')}}

WITH latest AS (
  SELECT
    extraction_date,
    source_json
  FROM {{source('PROD_LANDING', 'raw_prop_amm_metrics')}}
  QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
flattened AS (
SELECT 
    TO_DATE(f.value:"date"::string) AS date,
    f.value:"project"::string as project,
    f.value:"aggregator"::string as aggregator,
    f.value:"dau"::INT as dau,
    f.value:"txns"::INT as txns,
    f.value:"volume"::FLOAT as volume,
    f.value:"swaps_over_10k"::FLOAT as swaps_over_10k,
FROM latest l,
       LATERAL FLATTEN(input => PARSE_JSON(l.source_json)) f
    where f.value:"project"::string ILIKE 'humidifi'
)
SELECT 
    date,
    project,
    aggregator,
    dau,
    txns,
    volume,
    swaps_over_10k
 FROM flattened