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
--   5. gold_protocol_contracts on address → address dim flag (legacy single-parent + parallel _legacy column for soak)
--   6. gold_protocol_contracts_token_relationships — crosswalk-based per-pair anti-join
--      driving the Phase 3 `is_circulating_for_this_token__<flavor>` derivation
--      (see documentation/metrics/protocol_contracts_unified_design.md §4.B / §7.3).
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

    -- DECIMALS RESOLUTION — three-tier waterfall (see macros/evm/resolve_token_decimals.sql).
    -- Applies to all four native columns below (balance / daily_credits / daily_debits /
    -- daily_net_flow); the *_usd siblings are NULL on the tier-3 path because p.price_usd
    -- is NULL when CG has no entry.
    --   1. c.enforced_token_decimals — chain-enforced standard (e.g. Tempo TIP-20 = 6).
    --      Non-NULL only for chains where the token standard pins the value.
    --   2. cm.decimals — CoinGecko canonical (vw_coingecko_token_contracts_canonical).
    --      Same (chain, contract_address)-unique row pricing routes through, so the
    --      native + USD columns derive from a consistent CG row.
    --   3. pc_token.decimals — gold_protocol_contracts fallback for CG-absent tokens
    --      (ANGLE_USD, M, …). Fires only when cm.decimals is NULL. Recovers native
    --      amounts without conjuring a price.
    ab.balance_raw / pow(10, {{ resolve_token_decimals() }})::number(38,0) as balance_native,
    balance_native * p.price_usd as balance_usd,
    ab.daily_credits_raw / pow(10, {{ resolve_token_decimals() }})::number(38,0) as daily_credits_native,
    ab.daily_debits_raw / pow(10, {{ resolve_token_decimals() }})::number(38,0) as daily_debits_native,
    ab.daily_net_flow_raw / pow(10, {{ resolve_token_decimals() }})::number(38,0) as daily_net_flow_native,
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
    -- Phase 3 emits per-flavor flags via Option B two-filter NOT EXISTS anti-join
    -- against `gold_protocol_contracts_token_relationships` (see
    -- documentation/metrics/protocol_contracts_unified_design.md §4.B / §7.3).
    --
    -- The anti-join JOINs the crosswalk row to its dim row (`is_current = TRUE`)
    -- and applies BOTH IN-list filters (defense-in-depth):
    --   - dim `contract_type` ∈ `_scrubbed.contract_type_filter`
    --   - crosswalk `relationship_type` ∈ `_scrubbed.relationship_type_filter`
    -- Chain match enforced on both the dim JOIN and the crosswalk outer WHERE
    -- — protects against deterministic-deployment hex collisions across chains
    -- (§4.E primary use case).
    --
    -- Single-column-per-flavor — no from/to ambiguity at the balance grain, so
    -- the `_address_` infix used on the token-transfer-side flags is omitted.
    NOT EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = ab.artemis_chain_id
            and pctr.contract_address = ab.address
            and pctr.linked_artemis_chain_id = ab.artemis_chain_id
            and pctr.linked_token_address = ab.contract_address
            and pc.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > ab.block_date)
            and pctr.active_from <= ab.block_date
    ) as is_circulating_for_this_token__scrubbed,

    -- `_all` flavor: empty exclusion-set → every balance row is circulating.
    -- Anti-join short-circuits to TRUE; emit a constant rather than NOT EXISTS
    -- over an empty IN-list (which would compile but be wasteful).
    true as is_circulating_for_this_token__all,

    -- Backwards-compat bare-column alias = `_scrubbed` (design §5.A).
    -- Drops in Phase 5 alongside `parent_contract_address` retirement.
    is_circulating_for_this_token__scrubbed as is_circulating_for_this_token,

    -- TEMPORARY parallel `_legacy` column — old single-parent CASE-WHEN
    -- derivation; preserved for the Phase 3 soak-window row-level identity
    -- check (§7.3 success criteria). Drops in Phase 5 alongside
    -- `parent_contract_address`.
    NOT (
        pc_addr.contract_address is not null
        and pc_addr.parent_contract_address = ab.contract_address
        and pc_addr.contract_type in ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
    ) as is_circulating_for_this_token_legacy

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
