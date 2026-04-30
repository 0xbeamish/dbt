{{
    config(
        materialized="incremental",
        unique_key=["chain", "contract_address"],
        snowflake_warehouse='COMMON'
    )
}}
with
    abis_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    source("ETHEREUM_FLIPSIDE", "dim_contract_abis"),
                    source("ARBITRUM_FLIPSIDE", "dim_contract_abis"),
                    source("AVALANCHE_FLIPSIDE", "dim_contract_abis"),
                    source("BASE_FLIPSIDE", "dim_contract_abis"),
                    source("BSC_FLIPSIDE", "dim_contract_abis"),
                    source("GNOSIS_FLIPSIDE", "dim_contract_abis"),
                    source("OPTIMISM_FLIPSIDE", "dim_contract_abis"),
                    source("POLYGON_FLIPSIDE", "dim_contract_abis"),
                ]
            )
        }}
    )
SELECT
    SPLIT(_dbt_source_relation, '_')[0]::varchar AS chain,
    contract_address,
    abi,
    bytecode,
    dim_contract_abis_id,
    inserted_timestamp,
    modified_timestamp,
    abi_source AS upstream_source,
    'flipside' AS source
FROM abis_by_chain
WHERE
    1=1
    {% if is_incremental() %}
    AND (
        DATE(inserted_timestamp) >= (SELECT DATEADD('day', -3, MAX(inserted_timestamp)) FROM {{ this }}) OR
        DATE(modified_timestamp) >= (SELECT DATEADD('day', -3, MAX(modified_timestamp)) FROM {{ this }})
    )
    {% endif %}
