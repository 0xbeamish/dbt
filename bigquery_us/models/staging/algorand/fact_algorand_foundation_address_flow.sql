{{ config(materialized="table", tags=["algorand"]) }}

WITH inflows_outflows AS (
  SELECT
    DATE(t.block_timestamp) AS date,
    a.addr_id,
    a.address, 
    SUM(CASE WHEN t.to_addr_id = a.addr_id THEN t.value_float ELSE 0 END) AS inflow,
    SUM(CASE WHEN t.from_addr_id = a.addr_id THEN t.value_float ELSE 0 END) AS outflow
  FROM {{ source("nodely_public", "transactions_by_addr") }} t
  INNER JOIN {{ ref('fact_algorand_address_id') }} a
    ON t.addr_id = a.addr_id
  WHERE t.to_addr_id IN (SELECT addr_id FROM {{ ref('fact_algorand_address_id') }})
    OR t.from_addr_id IN (SELECT addr_id FROM {{ ref('fact_algorand_address_id') }})
  GROUP BY 1, 2, 3

  UNION ALL 
  
  SELECT
    DATE(t.block_timestamp) AS date,
    a.addr_id,
    a.address, 
    SUM(CASE WHEN t.to_addr_id = a.addr_id THEN t.value_float ELSE 0 END) AS inflow,
    SUM(CASE WHEN t.from_addr_id = a.addr_id THEN t.value_float ELSE 0 END) AS outflow
  FROM {{ source("nodely_algorand", "v_genesis_transactions") }} t
  INNER JOIN {{ ref('fact_algorand_address_id') }} a
    ON t.to_addr_id = a.addr_id
  WHERE t.to_addr_id IN (SELECT addr_id FROM {{ ref('fact_algorand_address_id') }})
    OR t.from_addr_id IN (SELECT addr_id FROM {{ ref('fact_algorand_address_id') }})
  GROUP BY 1, 2, 3
) 
SELECT
  date, 
  address, 
  SUM(inflow) - SUM(outflow) AS net_flow
FROM inflows_outflows
GROUP BY 1, 2
ORDER BY 1 DESC