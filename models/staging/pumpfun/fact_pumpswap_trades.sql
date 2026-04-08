{{
    config(
        materialized="incremental",
        snowflake_warehouse="SNOWPARK_WAREHOUSE",
        alias="fact_pumpswap_trades",
        incremental_strategy="merge",
        unique_key=['ez_swaps_id'],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with encoded_swaps as (
    SELECT
       *
    FROM {{ ref('fact_pumpswap_trades_encoded') }}
    WHERE (block_timestamp::date > '2025-03-19') --and block_timestamp::date < '2025-04-04')
    and encoded_data is not null
    {% if is_incremental() %}
    and block_timestamp::date > (select dateadd(day, -3, max(block_timestamp::date)) from {{ this }})
    {% endif %}
)

, pumpswap_idl AS (
  SELECT
    PARSE_JSON(idls.parquet_raw::STRING) AS idl
  FROM {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }} idls
  WHERE contract_address = 'pAMMBay6oceH9fJKBRHGP5D4bD4sWpmSwMn52FMfXEA'
)

, pumpswap_idl_old AS (
  SELECT
    PARSE_JSON(idls.parquet_raw::STRING) AS idl
  FROM {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }} idls
  WHERE contract_address = 'pAMMBay6oceH9fJKBRHGP5D4bD4sWpmSwMn52FMfXEA_old'
)

, decoded_swaps as (
    SELECT
        encoded_swaps.*,
        CASE
            WHEN encoded_swaps.block_timestamp < '2025-05-12 12:00:00.000' THEN PARSE_JSON(DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(pumpswap_idl_old.idl::STRING, encoded_data))
            WHEN encoded_swaps.block_timestamp >= '2025-05-12 12:00:00.000' THEN PARSE_JSON(DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(pumpswap_idl.idl::STRING, encoded_data))
        END AS decoded_data
    FROM encoded_swaps, pumpswap_idl, pumpswap_idl_old
)
, decoded_data_extract as (
    select
        d.*,
        CASE
            WHEN quote_mint = 'DEkqHyPN7GMRJ5cArtQFAWefqbZb33Hyf6s5iCwjEonT' THEN 9
            ELSE p.decimals
        END AS decimals,
        p.price,
        d.decoded_data:protocol_fee::NUMBER as protocol_fee,
        (protocol_fee / POW(10, decimals)) * price as fee,
        d.decoded_data:protocol_fee_basis_points::NUMBER as protocol_fee_basis_points,
        d.decoded_data:protocol_fee_recipient::STRING as protocol_fee_recipient,
        d.decoded_data:coin_creator_fee::NUMBER as creator_fee,
        d.decoded_data:coin_creator_basis_points::NUMBER as creator_fee_basis_points,
        d.decoded_data:coin_creator::STRING as creator,
        d.decoded_data:pool::STRING as pool,
        d.decoded_data:lp_fee::NUMBER as lp_fee,
        d.decoded_data:lp_fee_basis_points::NUMBER as lp_fee_basis_points,
        d.decoded_data:pool_quote_token_reserves::NUMBER as pool_quote_token_reserves
    from decoded_swaps d
    left join {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }} p
        on p.hour = date_trunc('hour', block_timestamp) and p.token_address = d.quote_mint
)
select
    swap_program,
    block_id,
    block_timestamp,
    tx_id,
    program_id,
    swapper,
    swap_from_mint,
    swap_from_symbol,
    swap_from_amount,
    swap_from_amount_usd,
    swap_to_mint,
    swap_to_symbol,
    swap_to_amount,
    swap_to_amount_usd,
    _log_id,
    inserted_timestamp,
    modified_timestamp,
    ez_swaps_id,
    quote_mint,
    event_name,
    encoded_data,
    decoded_data,
    decimals,
    price,
    protocol_fee,
    fee,
    protocol_fee_basis_points,
    protocol_fee_recipient,
    creator_fee,
    creator_fee_basis_points,
    creator,
    pool,
    lp_fee,
    lp_fee_basis_points,
    pool_quote_token_reserves
from decoded_data_extract
qualify row_number() over (partition by ez_swaps_id order by block_timestamp desc) = 1
