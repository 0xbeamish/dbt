{{ config(
    alias="raw_chains_seed",
    materialized="view",
    database="RAW",
    schema="CHAINS_METADATA"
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
    IS_STABLECOIN_SUPPORTED,
    IS_BAM_SUPPORTED,
    IS_EXPENSIVE,
    IS_TESTNET,
    IS_ACTIVE,
    ADDED_BY
from {{ ref("chains_seed") }}

