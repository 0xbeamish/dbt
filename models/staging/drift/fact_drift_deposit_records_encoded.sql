{# Resolve the table's max(block_date) at parse time so the delete+insert
   predicate doesn't embed a self-referential subquery against the target,
   which Snowflake's DELETE parser rejects. #}
{% set max_block_date = '1970-01-01' %}
{% if execute and is_incremental() %}
    {% set max_date_rs = run_query("select coalesce(max(block_date)::varchar, '1970-01-01') from " ~ this) %}
    {% if max_date_rs and max_date_rs.rows[0][0] %}
        {% set max_block_date = max_date_rs.rows[0][0] %}
    {% endif %}
{% endif %}

{{
    config(
        materialized="incremental",
        snowflake_warehouse="DRIFT",
        alias="fact_drift_deposit_records_encoded",
        unique_key=['tx_id', 'index'],
        cluster_by=['block_date'],
        incremental_strategy='delete+insert',
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_date >= dateadd(day, -3, '" ~ max_block_date ~ "'::date)"
        ]
    )
}}
WITH base AS (
    SELECT
        *,
        DATE(block_timestamp) AS block_date,
        log_messages.value::VARCHAR AS log_message
    FROM {{ source("SOLANA_FLIPSIDE", "fact_transactions") }} tx
    CROSS JOIN LATERAL FLATTEN(input => tx.log_messages) log_messages
    WHERE
        1=1
        AND succeeded = TRUE
        AND ARRAY_CONTAINS('dRiftyHA39MWEi3m9aunc5MzRF1JYuBsbn6VPcn33UH'::VARIANT, TRANSFORM(account_keys, a VARIANT -> a:pubkey))
        -- Min date that we want to start tracking deposits
        AND block_date >= DATE('2025-07-01')
        {% if is_incremental() %}
            AND block_date >= (select dateadd('day', -3, max(block_date)) from {{ this }})
        {% endif %}
)
SELECT
    *,
    base_64_to_base_58(SPLIT_PART(log_message, ' ', 3)) AS encoded_data,
FROM base
WHERE
    ARRAY_SIZE(SPLIT(log_message, ' ')) = 3
    AND log_message LIKE '%Program data:%'
    AND SUBSTR(BASE64_DECODE_BINARY(SPLIT_PART(log_message, ' ', 3)), 1, 8) = TO_BINARY('b4f1dacf66872c86', 'HEX')
