{{ config(
    alias="vw_transactions_enriched",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Enriched transactions view — gas pricing + protocol contracts classification
--
-- Joins fact_evm_transactions to:
--   1. gold_chains_metadata → gas_token_coingecko_id (for native token pricing)
--   2. daily_token_prices_by_id → native token price for gas_usd calculation
--   3. gold_protocol_contracts on to_address → contract classification (protocol, type)
--   4. gold_protocol_contracts on from_address → sender contract classification
--
-- The base table contains only on-chain extraction facts (tx_fee in native units).
-- Gas pricing (gas_usd) and contract classification are computed here so that
-- pricing corrections and dim reclassifications are reflected instantly without
-- rebuilding the base table.
--
-- Native token pricing uses gas_token_coingecko_id (not coingecko_id) to handle
-- L2s where the gas token differs from the chain identity token (e.g., Abstract
-- pays gas in ETH, not its own token).
--
-- Derives: gas_usd, native_token_price_usd, contract classification
-- All enrichment is always fresh — no materialization staleness.

select
    -- BASE TABLE COLUMNS (pass through)
    t.chain,
    t.artemis_chain_id,
    t.block_date,
    t.block_timestamp,
    t.block_number,
    t.transaction_hash,
    t.transaction_index,
    t.from_address,
    t.to_address,
    t.origin_function_signature,
    t.value,
    t.value_precise_raw,
    t.tx_fee,
    t.tx_succeeded,
    t.gas_used,
    t.effective_gas_price,
    t.gas_price,
    t.max_fee_per_gas,
    t.max_priority_fee_per_gas,
    t.tx_type,
    t.input_data,
    t.additional_chain_metadata,
    t.ingested_at,
    t.source_row_hash,

    -- GAS PRICING: native token price via gold_chains_metadata → daily_token_prices_by_id.
    -- gas_token_coingecko_id handles L2s where gas token != chain identity (e.g., Abstract → 'ethereum').
    -- tx_fee is already in native token units at Gold (ETH, not Wei).
    t.tx_fee * p.price as gas_usd,
    p.price as native_token_price_usd,

    -- TO_ADDRESS CLASSIFICATION (from protocol_contracts)
    -- Note: asset_class omitted — it describes token identity, not address classification.
    -- In the token_transfers pattern, asset_class belongs to the token contract join only.
    pc_to.protocol_code as to_protocol_code,
    pc_to.contract_type as to_contract_type,
    pc_to.contract_subtype as to_contract_subtype,

    -- FROM_ADDRESS CLASSIFICATION (from protocol_contracts)
    pc_from.protocol_code as from_protocol_code,
    pc_from.contract_type as from_contract_type,
    pc_from.contract_subtype as from_contract_subtype

from {{ ref("fact_evm_transactions") }} t
left join {{ ref("gold_chains_metadata") }} c
    on t.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join {{ ref("daily_token_prices_by_id") }} p
    on c.gas_token_coingecko_id = p.coingecko_id
    and t.block_date = p.date
left join {{ ref("gold_protocol_contracts") }} pc_to
    on t.to_address = pc_to.contract_address
    and t.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
left join {{ ref("gold_protocol_contracts") }} pc_from
    on t.from_address = pc_from.contract_address
    and t.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
