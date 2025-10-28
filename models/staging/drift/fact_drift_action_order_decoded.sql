{{
    config(
        materialized="incremental",
        snowflake_warehouse="SNOWPARK_WAREHOUSE",
        alias="fact_drift_action_order_decoded",
        incremental_strategy="merge",
        unique_key=['tx_id', 'index'],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        full_refresh=var("full_refresh", false),
    )
}}


{% set start_date = var('start_date', '') %}
{% set end_date = var('end_date', '') %}

with encoded_data as (
    select *
    from {{ ref('fact_drift_action_order_encoded') }}
    WHERE
    {% if start_date and end_date %}
        DATE(block_timestamp) >= to_date('{{ start_date }}')
        AND DATE(block_timestamp) < to_date('{{ end_date }}')
    {% elif is_incremental() %}
        DATE(block_timestamp) >= (select dateadd('day', -1, max(block_date)) from {{ this }})
    {% else %}
        -- this is expected to break. We don't want to full refresh without start + end date range
        WHERE 1=1
    {% endif %}
)
, drift_idl AS (
    SELECT
        PARSE_JSON(idls.parquet_raw::STRING) AS idl
    FROM {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }} idls
    WHERE contract_address = 'dRiftyHA39MWEi3m9aunc5MzRF1JYuBsbn6VPcn33UH'
    LIMIT 1
),
decoded_data_cte as (
    SELECT
        tx_id
        , signers
        , index
        , block_date
        , block_timestamp
        , log_message
        , encoded_data
        , PARSE_JSON(PC_DBT_DB.PROD.DECODE_SOLANA_INNER_INSTRUCTION_BATCH(drift_idl.idl::STRING, encoded_data)) AS decoded_data
    FROM encoded_data, drift_idl
)
SELECT
    tx_id
    , index
    , max_by(signers, block_timestamp) as signers
    , max_by(block_date, block_timestamp) as block_date
    , max(block_timestamp) as block_timestamp
    , max_by(log_message, block_timestamp) as log_message
    , max_by(encoded_data, block_timestamp) as encoded_data
    , max_by(decoded_data, block_timestamp) as decoded_data
FROM decoded_data_cte
group by tx_id, index
