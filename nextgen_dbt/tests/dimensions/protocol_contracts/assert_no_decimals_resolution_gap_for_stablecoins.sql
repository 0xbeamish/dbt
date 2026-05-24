{{ config(severity='warn', snowflake_warehouse='NEXTGEN_TESTING_MEDIUM') }}

-- Singular test: for every stablecoin in gold_protocol_contracts, at least one
-- of the three decimals-waterfall tiers must resolve non-NULL. Returns rows on
-- violation; passes on empty.
--
-- Tier ordering mirrors the resolve_token_decimals macro:
--   1. ce.enforced_token_decimals  — chain-level override (gold_chains_metadata)
--   2. cg.cg_decimals              — CoinGecko canonical (vw_coingecko_token_contracts_canonical)
--   3. s.pc_decimals               — protocol_contracts seed fallback (gold_protocol_contracts)
--
-- A NULL coalesce means amount_native resolves to NULL for every row that joins
-- this token in any enriched view, guaranteeing a parity gap on the _scrubbed
-- axis. Catches the gap at dim-edit time before any cube refresh propagates it.
-- Output includes protocol_code + per-tier values so the operator can see WHICH
-- protocol is the gap source and WHICH tier to fill.

with stablecoins as (
    select
        chain,
        contract_address,
        protocol_code,
        decimals as pc_decimals
    from {{ ref('gold_protocol_contracts') }}
    where is_current
      and asset_class = 'stablecoin'
),
chain_enforced as (
    select chain, enforced_token_decimals
    from {{ ref('gold_chains_metadata') }}
    where is_current
),
cg_canonical as (
    select chain, contract_address, decimals as cg_decimals
    from {{ ref('vw_coingecko_token_contracts_canonical') }}
)
select
    s.chain,
    s.contract_address,
    s.protocol_code,
    s.pc_decimals,
    ce.enforced_token_decimals,
    cg.cg_decimals
from stablecoins s
left join chain_enforced ce
    on s.chain = ce.chain
left join cg_canonical cg
    on s.chain = cg.chain
    and s.contract_address = cg.contract_address
where coalesce(ce.enforced_token_decimals, cg.cg_decimals, s.pc_decimals) is null
