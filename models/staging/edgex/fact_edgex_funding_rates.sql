{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
    )
}}

WITH contracts AS (
  SELECT
    contract.value:contractId::string   AS contract_id,
    contract.value:contractName::string AS contract_name_raw,
    t.extraction_date,
    ROW_NUMBER() OVER (
      PARTITION BY contract.value:contractId::string
      ORDER BY t.extraction_date DESC
    ) AS rn
  FROM {{ source("PROD_LANDING", "raw_edgex_contract_list") }} t
  CROSS JOIN LATERAL FLATTEN(input => PARSE_JSON(t.source_json):data:contractList) AS contract
),
funding AS (
  SELECT
    TO_DATE(
      TO_TIMESTAMP_NTZ(TRY_TO_NUMBER(inner.value:fundingTime::string) / 1000)
    ) AS date,
    inner.value:contractId::string AS contract_id,
    TRY_TO_DOUBLE(inner.value:fundingRate::string) AS funding_rate
  FROM {{ source("PROD_LANDING", "raw_edgex_funding_rate") }} fr
  CROSS JOIN LATERAL FLATTEN(input => PARSE_JSON(fr.source_json)) AS outer
  CROSS JOIN LATERAL FLATTEN(input => outer.value:response:data:dataList) AS inner
)

SELECT
  f.date,
  UPPER(
    REGEXP_REPLACE(ANY_VALUE(c.contract_name_raw), '(2?USD$|USD$|2$)', '')
  ) AS token,
  f.contract_id,
  AVG(f.funding_rate) AS funding_rate
FROM funding f
LEFT JOIN contracts c
  ON c.contract_id = f.contract_id
 AND c.rn = 1
GROUP BY
  f.date,
  f.contract_id
ORDER BY
  f.date DESC,
  f.contract_id