{{ config(
    alias='fact_stellar_token_transfers',
    materialized='view',
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    group='stellar_core'
) }}

{#
    GOLD.STELLAR: General Stellar token transfers — unified classic + Soroban
    via is_soroban discriminator. NOT stablecoin-scoped; downstream views
    filter to stablecoin at query time (mirrors EVM fact_evm_token_transfers
    pattern — general at core/, scope filters at consumers).

    Pure pass-through view over the gold-layer model gold_stellar_token_transfers
    (which is itself the iceberg-federated read from
    LEGACY_PROD.gold_stellar_token_transfers_iceberg). Lives at core/stellar/
    for organizational consistency with the EVM core/ pattern; downstream
    consumers ref this model rather than the gold-layer model so the layering
    is explicit.

    No detection bridge / metadata_recency watermark — Stellar has no
    Soroban ABI registry analogous to EVM's gold_events_metadata, so there's
    no SCD2 event-type dim to detect changes against. Stablecoin-contract
    detection lives at the cube layer (_sc_stellar_detected_contracts).
    Per slice-5 design discussion 2026-05-18.
#}

select
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    transaction_id,
    transfer_index,
    transfer_type,
    from_address,
    to_address,
    to_muxed,
    from_address_type,
    to_address_type,
    contract_address,
    symbol,
    asset_code,
    asset_issuer,
    asset_type,
    contract_id,
    amount,
    source_value,
    event_topic,
    event_type,
    is_soroban,
    unique_key,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ ref('gold_stellar_token_transfers') }}
