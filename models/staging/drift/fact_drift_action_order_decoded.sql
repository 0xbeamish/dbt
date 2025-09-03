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
        block_date >= to_date('{{ start_date }}')
        AND block_date <= to_date('{{ end_date }}')
    {% elif is_incremental() %}
        block_date >= (select dateadd('day', -2, max(block_date)) from {{ this }})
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
)
, decoded_data AS (
  SELECT 
    encoded_data.*,
    PARSE_JSON(PC_DBT_DB.PROD.DECODE_SOLANA_INNER_INSTRUCTION(drift_idl.idl::STRING, encoded_data)) AS decoded_data
  FROM encoded_data, drift_idl
)
, fill_data as (
    select 
        decoded_data:"market_index"::number as market_index
        , tx_id
        , index
        , signers[0]::string as user_address
        , TO_TIMESTAMP(decoded_data:ts) as timestamp
        , decoded_data:"action"::string as action 
        , decoded_data:"oracle_price"::number as oracle_price
        , case 
            when decoded_data:"base_asset_amount_filled" = 'none' then null 
            else TRY_CAST(decoded_data:"base_asset_amount_filled"::STRING AS DOUBLE)
        end as base_asset_amount_filled
        , decoded_data:"maker"::string as maker
        , CASE 
            WHEN decoded_data:"maker_fee" = 'none' THEN NULL
            ELSE TRY_CAST(decoded_data:"maker_fee"::STRING AS DOUBLE)
        END as maker_fee
        , decoded_data:"maker_order_direction"::string as maker_order_direction
        , CASE 
            WHEN decoded_data:"maker_order_base_asset_amount" = 'none' THEN NULL
            ELSE TRY_CAST(decoded_data:"maker_order_base_asset_amount"::STRING AS DOUBLE)
        END as maker_order_base_asset_amount
        , decoded_data:"referrer_reward" as referrer_reward
        , CASE 
            WHEN decoded_data:"fill_record_id" = 'none' THEN NULL
            ELSE TRY_CAST(decoded_data:"fill_record_id"::STRING AS DOUBLE)
        END as fill_record_id
        , decoded_data:"filler"::string as filler
        , CASE 
            WHEN decoded_data:"filler_reward" = 'none' THEN NULL
            ELSE TRY_CAST(decoded_data:"filler_reward"::STRING AS DOUBLE)
        END as filler_reward
        , CASE 
            WHEN decoded_data:"quote_asset_amount_filled" = 'none' THEN NULL
            ELSE TRY_CAST(decoded_data:"quote_asset_amount_filled"::STRING AS DOUBLE)
        END as quote_asset_amount_filled
        , decoded_data:"taker"::string as taker 
        , CASE 
            WHEN decoded_data:"taker_order_base_asset_amount" = 'none' THEN NULL
            ELSE TRY_CAST(decoded_data:"taker_order_base_asset_amount"::STRING AS DOUBLE)
        END as taker_order_base_asset_amount
        , decoded_data:"taker_order_direction"::string as taker_order_direction
        , decoded_data:market_type::string as market_type
        , decoded_data
    from decoded_data
)
, market_data as (
    select 
        distinct 
            contract_index
            , ticker_id
    from pc_dbt_db.prod.fact_drift_markets
)
select 
    market_index
    , tx_id
    , index
    , ticker_id
    , user_address
    , timestamp
    , action 
    , oracle_price / POW(10, 6) as oracle_price
    , base_asset_amount_filled
    , maker
    , maker_fee
    , maker_order_direction 
    , maker_order_base_asset_amount / POW(10, 9) as maker_order_base_asset_amount
    , referrer_reward
    , fill_record_id
    , filler
    , filler_reward
    , quote_asset_amount_filled / POW(10, 6) as quote_asset_amount_filled
    , taker 
    , taker_order_base_asset_amount / POW(10, 9) as taker_order_base_asset_amount
    , taker_order_direction
    , market_type
from fill_data as o 
left join market_data as m on o.market_index = m.contract_index
