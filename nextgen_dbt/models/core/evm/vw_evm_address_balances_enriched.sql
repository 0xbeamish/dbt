{{ config(
    alias="vw_address_balances_enriched",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Enriched address balances view — decimals + pricing + token identity + address dim flags
--
-- Joins fact_evm_address_balances to:
--   1. gold_chains_metadata → enforced_token_decimals (chain-level override)
--   2. vw_coingecko_token_contracts_canonical → per-contract decimals.
--      Canonical (chain, contract_address)-unique surface; same cg row that pricing
--      routes through, so balance_native and balance_usd derive from a consistent CG row.
--   3. vw_coingecko_daily_token_observations_by_chain → price_usd, token_symbol (#4200; was daily_token_prices_by_chain pre-#4200)
--   4. gold_protocol_contracts on contract_address → token identity (stablecoin, wrapped, etc.)
--   5. gold_protocol_contracts on address → address dim flag (is_circulating_for_this_token)
--
-- This is an address:date:token:amount dataset with dim flags materialized on the view.
-- The view encodes what we KNOW (this address is a reserve for this token) — consumers
-- decide how to USE it (e.g., exclude from circulating supply, filter for treasury analysis).
-- No conditional calculations baked in.

select
    -- BASE TABLE COLUMNS (pass through)
    ab.chain,
    ab.artemis_chain_id,
    ab.vm_type,
    ab.block_date,
    ab.address,
    ab.contract_address,
    ab.daily_credits_raw,
    ab.daily_debits_raw,
    ab.daily_net_flow_raw,
    ab.balance_raw,
    ab.transfer_count,

    -- DECIMALS RESOLUTION: chain-enforced standard takes precedence over CoinGecko.
    -- enforced_token_decimals is non-NULL only for chains where the token standard
    -- mandates a fixed value (e.g., Tempo TIP-20 = 6). For most chains it's NULL,
    -- falling through to per-contract decimals from the CANONICAL CoinGecko contract
    -- view — the same (chain, contract_address)-unique row that the pricing view
    -- (vw_coingecko_daily_token_observations_by_chain) joins through. This ensures
    -- balance_native uses decimals from the same cg_id as the price_usd in balance_usd.
    ab.balance_raw / pow(10, coalesce(c.enforced_token_decimals, cm.decimals))::number(38,0) as balance_native,
    balance_native * p.price_usd as balance_usd,
    ab.daily_credits_raw / pow(10, coalesce(c.enforced_token_decimals, cm.decimals))::number(38,0) as daily_credits_native,
    ab.daily_debits_raw / pow(10, coalesce(c.enforced_token_decimals, cm.decimals))::number(38,0) as daily_debits_native,
    ab.daily_net_flow_raw / pow(10, coalesce(c.enforced_token_decimals, cm.decimals))::number(38,0) as daily_net_flow_native,
    daily_credits_native * p.price_usd as daily_credits_usd,
    daily_debits_native * p.price_usd as daily_debits_usd,
    daily_net_flow_native * p.price_usd as daily_net_flow_usd,

    -- PRICING
    p.price_usd as price_usd,
    p.token_symbol,

    -- TOKEN IDENTITY (what token is this?)
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,

    -- ADDRESS DIM FLAG — circulating vs reserve for this specific token.
    -- Predicate covers the treasury / bridge / peg_stability_mechanism / premint umbrella per
    -- Fork C5 (see metrics/decisions_log.md). Parity logic filters
    -- on is_circulating_for_this_token = TRUE to mirror legacy supply zeroing
    -- (macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39).
    -- Single-column flag — no from/to ambiguity at the balance grain, so the
    -- `_address_` infix used on the token-transfer-side flags is omitted here.
    NOT (
        pc_addr.contract_address is not null
        and pc_addr.parent_contract_address = ab.contract_address
        and pc_addr.contract_type in ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
    ) as is_circulating_for_this_token

from {{ ref("fact_evm_address_balances") }} ab
left join {{ ref("gold_chains_metadata") }} c
    on ab.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join {{ ref("vw_coingecko_token_contracts_canonical") }} cm
    on ab.chain = cm.chain
    and ab.contract_address = cm.contract_address
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on ab.block_date = p.price_date
    and ab.chain = p.chain
    and ab.contract_address = p.contract_address
left join {{ ref("gold_protocol_contracts") }} pc_token
    on ab.contract_address = pc_token.contract_address
    and ab.artemis_chain_id = pc_token.artemis_chain_id
    and pc_token.is_current = true
left join {{ ref("gold_protocol_contracts") }} pc_addr
    on ab.address = pc_addr.contract_address
    and ab.artemis_chain_id = pc_addr.artemis_chain_id
    and pc_addr.is_current = true
