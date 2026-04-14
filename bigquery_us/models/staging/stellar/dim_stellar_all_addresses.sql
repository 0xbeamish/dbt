{{
    config(
        materialized="incremental",
        unique_key=["address"],
        incremental_strategy="merge",
        tags=["bitcoin-data"]
    )
}}

WITH source_data AS (
    SELECT contract_id, txn_account, batch_run_date as last_updated
    FROM {{ source("CRYPTO_STELLAR_DBT", "enriched_history_operations_soroban") }}
    {% if is_incremental() %}
        WHERE batch_run_date > (SELECT MAX(last_updated) FROM {{ this }})
    {% endif %}
),
union_data AS (
    SELECT trim(contract_id) AS address, 'contract_address' AS transaction_trace_type, last_updated FROM source_data
    UNION ALL
    SELECT trim(txn_account) AS address, 'from_address' AS transaction_trace_type, last_updated FROM source_data    
)
SELECT 
    address,
    ARRAY_AGG(DISTINCT transaction_trace_type) AS transaction_trace_type,
    NULL AS address_type,
    'stellar' AS chain,
    MAX(last_updated) AS last_updated
FROM union_data
WHERE address IS NOT NULL
GROUP BY address 