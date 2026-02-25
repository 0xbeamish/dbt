{{ config(
    alias="chains",
    materialized="view",
    database="RAW",
    schema="CHAINS_METADATA",
    group="dimensions"
) }}

select
    CHAIN,
    VM_TYPE,
    CHAIN_ID_FORMAT,
    CHAIN_ID_NUMBER,
    LEGACY_CHAIN_AGNOSTIC_ID,
    NATIVE_TOKEN_SYMBOL,
    NATIVE_TOKEN_DECIMALS,
    CHAIN_TYPE,
    CHAIN_CATEGORY,
    COINGECKO_ID,
    WORMHOLE_ID,
    GAS_TOKEN_SYMBOL,
    GAS_TOKEN_DECIMALS,
    GAS_TOKEN_COINGECKO_ID,
    SETTLEMENT_CHAIN_ID,
    TECH_STACK,
    DA_LAYER,
    DISPLAY_NAME,
    BLOCK_EXPLORER_URL,
    IS_STABLECOIN_SUPPORTED,
    IS_BAM_SUPPORTED,
    IS_EXPENSIVE,
    IS_TESTNET,
    IS_ACTIVE,
    ADDED_BY
from {{ ref("chains_seed") }}

