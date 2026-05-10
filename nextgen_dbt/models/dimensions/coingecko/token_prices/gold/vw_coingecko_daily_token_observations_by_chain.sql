{{ config(
    alias="vw_coingecko_daily_token_observations_by_chain",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

{#
    GOLD VIEW — chain-expanded pricing: `(price_date, chain, contract_address)`.
    Inner-joins the daily fact to the CANONICAL `(chain, contract_address)`-unique
    token-contracts surface so every token with a chain mapping fans out to all
    its chains at query time.

    JOIN TARGET — `vw_coingecko_token_contracts_canonical` (NOT
    `gold_coingecko_token_contracts`). This view is `(chain, contract_address)`
    unique by construction (3-rule precedence on the SCD2 base — see
    `coingecko/token_contracts/gold/vw_coingecko_token_contracts_canonical.sql`).
    Joining the SCD2 base directly fans out per-`(chain, contract_address)` price
    rows by 2x-4x for the ~16 collision pairs where CoinGecko keeps multiple
    `coingecko_token_id` values pointing at the same on-chain contract (rebrands,
    bridge variants, OFT pegs, CG metadata bugs). The canonical view collapses
    those to a single deterministic winner per pair (or excludes the pair
    entirely when the override seed flags `canonical_coingecko_token_id = NULL`,
    e.g. Tempo pathUSD where no CG id is correct).

    The 2 Tempo pathUSD pairs (`tempo 0x20c0...01eb73`,
    `tempo 0x20c0...0e8b50`) drop OUT of this view's output as a consequence —
    downstream consumers JOINing through this view receive NULL price/symbol
    for those contracts. Pricing for Tempo pathUSD remains a documented
    follow-up; see `coingecko/token_prices/seeds/CLAUDE.md` price-overrides
    schema gap.

    Native coins naturally fall OUT of this view (F3): they have no row in
    `gold_coingecko_token_contracts` (nor the canonical view). For native-coin
    pricing, join the base fact directly on `coingecko_token_id`, using
    `gold_chains_metadata.gas_token_coingecko_id` as the bridge from
    `fact.chain` to the coingecko id.
#}

select
    p.price_date,
    c.chain,
    c.contract_address,
    c.token_symbol,
    c.decimals,
    p.coingecko_token_id,
    p.price_usd,
    p.market_cap_usd,
    p.total_volume_usd,
    p.circulating_supply,
    p.coingecko_observed_at,
    p.extraction_at,
    p.source_system
from {{ ref('gold_coingecko_daily_token_observations') }} p
inner join {{ ref('vw_coingecko_token_contracts_canonical') }} c
    on p.coingecko_token_id = c.coingecko_token_id
