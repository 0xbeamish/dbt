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
        alias="fact_drift_action_order_encoded",
        unique_key=['tx_id', 'index'],
        cluster_by=['block_date'],
        incremental_strategy='delete+insert',
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_date >= dateadd(day, -2, '" ~ max_block_date ~ "'::date)"
        ]
    )
}}


{% set start_date = var('start_date', '') %}
{% set end_date = var('end_date', '') %}

WITH base AS (
    SELECT 
        *,
        DATE(block_timestamp) AS block_date,
        log_messages.value::VARCHAR AS log_message
    -- TODO: source macro
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_transactions') }} tx
    CROSS JOIN LATERAL FLATTEN(input => tx.log_messages) log_messages
    WHERE 1=1
        AND succeeded = TRUE 
        AND ARRAY_CONTAINS('dRiftyHA39MWEi3m9aunc5MzRF1JYuBsbn6VPcn33UH'::VARIANT, TRANSFORM(account_keys, a VARIANT -> a:pubkey))
        {% if start_date and end_date %}
            AND DATE(block_timestamp) >= to_date('{{ start_date }}')
            AND DATE(block_timestamp) <= to_date('{{ end_date }}')
        {% elif is_incremental() %}
            AND DATE(block_timestamp) >= (select dateadd('day', -2, max(block_date)) from {{ this }})
        {% else %}
            -- this is expected to break. We don't want to full refresh without start + end date range
            WHERE 1=1
        {% endif %}
)
SELECT 
    *,
    pc_dbt_db.prod.base_64_to_base_58(SPLIT_PART(log_message, ' ', 3)) as encoded_data
FROM base
WHERE (log_message LIKE '%Program log:%' 
    OR log_message LIKE '%Program data:%')
    -- Do regex match instead later for logs LIKE '%Program data:%' too
    AND ARRAY_SIZE(SPLIT(log_message, ' ')) = 3 -- Program log: somedata
    AND TRY_BASE64_DECODE_BINARY(SPLIT_PART(log_message, ' ', 3)) IS NOT NULL -- Valid hex
    -- AND program_invoked = 'dRiftyHA39MWEi3m9aunc5MzRF1JYuBsbn6VPcn33UH'
    AND SUBSTR(BASE64_DECODE_BINARY(SPLIT_PART(log_message, ' ', 3)), 1, 8) = TO_BINARY('E0344347C2ED6D01', 'HEX')
