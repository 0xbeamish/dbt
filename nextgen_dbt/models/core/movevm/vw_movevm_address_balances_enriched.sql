{{ config(
    alias="vw_address_balances_enriched",
    materialized="view",
    database="GOLD",
    schema="MOVEVM",
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    group="movevm_core"
) }}

-- Enriched address balances view — decimals + pricing + token identity + address dim flags
--
-- Joins fact_movevm_address_balances to:
--   1. gold_chains_metadata → enforced_token_decimals (chain-level override)
--   2. coingecko_contract_metadata → per-contract decimals
--   3. vw_coingecko_daily_token_observations_by_chain → price_usd, token_symbol (#4387; was daily_token_prices_by_chain pre-#4387)
--   4. gold_protocol_contracts on contract_address → token identity (stablecoin, wrapped, etc.)
--   5. gold_protocol_contracts on address → address dim flags (is_reserve_for_this_token)
--
-- Mirrors vw_evm_address_balances_enriched. Reserve flag is empty today on MoveVM
-- (no treasury/bridge rows seeded in gold_protocol_contracts for MoveVM); auto-flips
-- non-zero when the address-labels integration lands. Same forward-compat shape as
-- the per-VM stablecoin cube.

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
    p.token_symbol as token_symbol,

    -- TOKEN IDENTITY (what token is this?)
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,

    -- ADDRESS DIM FLAG (is this address a reserve for this specific token?)
    -- Phase 3: derives from the Option B two-filter EXISTS anti-join against
    -- `gold_protocol_contracts_token_relationships` (see
    -- documentation/metrics/protocol_contracts_unified_design.md §4.B / §7.3).
    -- MoveVM legacy IN-list (`treasury`, `bridge`) is preserved verbatim —
    -- relationship_type list mirrors the per-type mapping (treasury →
    -- token_issuer_held, bridge → token_bridge_lock). No flavoring (no MoveVM
    -- supply cube downstream); single column.
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = ab.artemis_chain_id
            and pctr.contract_address = lower(ab.address)
            and pctr.linked_artemis_chain_id = ab.artemis_chain_id
            and pctr.linked_token_address = lower(ab.contract_address)
            and pc.contract_type in ('treasury', 'bridge')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > ab.block_date)
            and pctr.active_from <= ab.block_date
    ) as is_reserve_for_this_token

from {{ ref("fact_movevm_address_balances") }} ab
left join {{ ref("gold_chains_metadata") }} c
    on ab.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join {{ ref("coingecko_contract_metadata") }} cm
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
