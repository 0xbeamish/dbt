{{
    config(
        materialized="incremental",
        unique_key=["address"],
        incremental_strategy="merge",
    )
}}

WITH source_data AS (
    SELECT contract_address, from_address, block_timestamp as last_updated
    FROM {{ ref("fact_injective_transactions_silver_bigquery_v2") }}
    {% if is_incremental() %}
        WHERE block_timestamp > (SELECT MAX(last_updated) FROM {{ this }})
    {% endif %}
),
union_data AS (
    SELECT trim(contract_address) AS address, 'contract_address' AS transaction_trace_type, last_updated FROM source_data
    UNION ALL
    SELECT trim(from_address) AS address, 'from_address' AS transaction_trace_type, last_updated FROM source_data    
)
SELECT 
    address,
    ARRAY_AGG(DISTINCT transaction_trace_type) AS transaction_trace_type,
    NULL AS address_type,
    'injective' AS chain,
    MAX(last_updated) AS last_updated
FROM union_data
WHERE address IS NOT NULL
GROUP BY address 