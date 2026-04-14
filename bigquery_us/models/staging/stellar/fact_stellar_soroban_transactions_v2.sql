{{
    config(
        materialized="table",
        tags=["bitcoin-data"]
    )
}}
-- Soroban operations enriched with labels
SELECT
  a.op_id,
  a.transaction_id,
  a.contract_id,
  b.name,
  b.friendly_name,
  COALESCE(CAST(b.app as string), 'Unlabeled') as app,
  COALESCE(CAST(b.category as string), 'Unlabeled') as category,
  COALESCE(CAST(b.sub_category as string), 'Unlabeled') as sub_category,
  -- Pulling date of the transaction due to sparsity in labels
  DATE(DATE_TRUNC(closed_at, DAY)) AS last_updated
FROM
  {{ source("CRYPTO_STELLAR_DBT", "enriched_history_operations_soroban") }} a
LEFT JOIN {{ source("ARTEMIS_STELLAR_CONTRACTS", "stellar_contracts_v2") }} b
  ON LOWER(cast(a.contract_id as string)) = LOWER(cast(b.address as string))
