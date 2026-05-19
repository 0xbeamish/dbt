{{ config(
    alias='vw_address_balances_enriched',
    materialized='view',
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    group='stellar_core'
) }}

{# GOLD.STELLAR.VW_ADDRESS_BALANCES_ENRICHED — enriched per-(address, asset, day)
   balances.

   Mirrors vw_evm_address_balances_enriched: joins decimals + pricing + token
   identity + reserve detection over fact_stellar_address_balances (the
   reconstructed running-balance fact).

   Joins:
     1. gold_chains_metadata (c)              — enforced_token_decimals override
     2. coingecko_contract_metadata (cm)      — per-contract decimals fallback
     3. vw_coingecko_daily_token_observations_by_chain (p) — price_usd + symbol
     4. gold_protocol_contracts (pc_token)    — token identity
     5. gold_protocol_contracts (pc_addr)     — is_reserve_for_this_token flag

   Stellar-specific differences from EVM:
   - balance_native passes through unchanged (Stellar bronze pre-applies SDF
     decimal adjustment). EVM divides balance_raw by 10^decimals. The
     decimals column is still emitted for downstream consumers that need to
     scale source-of-truth fields not pre-adjusted.
   - Address joins use direct equality — NO lower() on Stellar Base32. #}

select
    -- BASE TABLE COLUMNS (pass through from fact)
    ab.chain,
    ab.artemis_chain_id,
    ab.vm_type,
    ab.block_date,
    ab.address,
    ab.contract_address,
    ab.daily_credits_native,
    ab.daily_debits_native,
    ab.daily_net_flow_native,
    ab.balance_native,
    ab.transfer_count,

    -- USD-priced columns (NULL when price missing — no silent zero)
    (ab.balance_native * p.price_usd)::float as balance_usd,
    (ab.daily_credits_native * p.price_usd)::float as daily_credits_usd,
    (ab.daily_debits_native * p.price_usd)::float as daily_debits_usd,
    (ab.daily_net_flow_native * p.price_usd)::float as daily_net_flow_usd,
    p.price_usd as price_usd,

    -- 2-tier symbol coalesce: pricing-view → protocol_contracts
    coalesce(p.token_symbol, pc_token.token_symbol) as token_symbol,

    -- Decimals (kept for downstream consumers; balance_native is already adjusted)
    coalesce(c.enforced_token_decimals, cm.decimals) as decimals,

    -- TOKEN IDENTITY
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,
    pc_token.peg_currency as token_peg_currency,

    -- ADDRESS DIM FLAG: is this address a reserve FOR THIS specific token?
    (
        pc_addr.contract_address is not null
        and pc_addr.parent_contract_address = ab.contract_address
        and pc_addr.contract_type in ('treasury', 'bridge', 'premint')
    ) as is_reserve_for_this_token

from {{ ref('fact_stellar_address_balances') }} ab
left join {{ ref('gold_chains_metadata') }} c
    on ab.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join {{ ref('coingecko_contract_metadata') }} cm
    on ab.chain = cm.chain
    and ab.contract_address = cm.contract_address
left join {{ ref('vw_coingecko_daily_token_observations_by_chain') }} p
    on ab.block_date = p.price_date
    and ab.chain = p.chain
    and ab.contract_address = p.contract_address
left join {{ ref('gold_protocol_contracts') }} pc_token
    on ab.contract_address = pc_token.contract_address
    and ab.artemis_chain_id = pc_token.artemis_chain_id
    and pc_token.is_current = true
left join {{ ref('gold_protocol_contracts') }} pc_addr
    on ab.address = pc_addr.contract_address
    and ab.artemis_chain_id = pc_addr.artemis_chain_id
    and pc_addr.is_current = true
