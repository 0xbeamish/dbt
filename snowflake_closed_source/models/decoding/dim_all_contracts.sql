{{
    config(
        materialized="incremental",
        unique_key=["chain", "contract_address"],
        snowflake_warehouse='COMMON'
    )
}}

with
    contracts_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    source("ETHEREUM_FLIPSIDE", "dim_contracts"),
                    source("ARBITRUM_FLIPSIDE", "dim_contracts"),
                    source("AVALANCHE_FLIPSIDE", "dim_contracts"),
                    source("BASE_FLIPSIDE", "dim_contracts"),
                    source("BSC_FLIPSIDE", "dim_contracts"),
                    source("GNOSIS_FLIPSIDE", "dim_contracts"),
                    source("OPTIMISM_FLIPSIDE", "dim_contracts"),
                    source("POLYGON_FLIPSIDE", "dim_contracts"),
                ]
            )
        }}
    )
SELECT
    SPLIT(_dbt_source_relation, '_')[0]::varchar AS chain,
    address AS contract_address,
    symbol,
    name,
    decimals,
    created_block_number,
    created_block_timestamp,
    created_tx_hash,
    creator_address,
    dim_contracts_id,
    inserted_timestamp,
    modified_timestamp,
    'flipside' AS source
FROM contracts_by_chain
WHERE
    1=1
    {% if is_incremental() %}
    AND (
        DATE(inserted_timestamp) >= (SELECT DATEADD('day', -3, MAX(inserted_timestamp)) FROM {{ this }}) OR
        DATE(modified_timestamp) >= (SELECT DATEADD('day', -3, MAX(modified_timestamp)) FROM {{ this }})
    )
    {% endif %}
