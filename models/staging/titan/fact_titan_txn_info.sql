{{
    config(
        materialized="incremental",
        snowflake_warehouse="TITAN",
        unique_key="date",
    )
}}

SELECT 
    block_timestamp::date AS date,
    COUNT(DISTINCT CASE WHEN succeeded = FALSE THEN tx_id END) AS failed_txns,
    COUNT(DISTINCT CASE WHEN succeeded = TRUE THEN tx_id END) AS success_txns,
    (COUNT(DISTINCT CASE WHEN succeeded = TRUE THEN tx_id END) * 100.0) 
        / NULLIF(COUNT(DISTINCT tx_id), 0) AS success_pct
FROM {{ source("SOLANA_FLIPSIDE", "fact_events") }}
WHERE LOWER(program_id) = LOWER('T1TANpTeScyeqVzzgNViGDNrkQ6qHz9KrSBS4aNXvGT')
{% if is_incremental() %}
    and block_timestamp >= dateadd(day, -3, to_date(sysdate()))
    {% else %}
    and block_timestamp >= '2024-11-07'
{% endif %}
GROUP BY 1
ORDER BY 1