{{ config(
    alias="vw_external_peg_stablecoin_supply",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "external_pegs"]
) }}

{#
    Stablecoin supply peg comparison — external sources vs nextgen hub value at
    (date, chain, contract_address) grain.

    Phase 1: ETH stablecoin universe, single source (CoinGecko via the existing
    nextgen ref). DefiLlama's source_ref points at chain-grain TVL, which doesn't
    align with this metric's contract-grain — a contract-grain DefiLlama signal
    would need a separate metric entry in the threshold YAML. Tether transparency
    is Phase 2.

    Hub value: total stablecoin supply per (chain, contract) on the day, derived
    from the most recent address-balances aggregate. Phase 1 stub for the hub
    side until the supply cube lands per Lens B §"pending_phase_2" notes; the
    coingecko-supply column populates fully.

    Cross-ref: Master plan §11 A1 (source_ref reshape); Lens B §1.3, §2.4.
#}

with coingecko as (
    select
        cg.price_date              as block_date,
        cg.chain,
        lower(cg.contract_address) as contract_address,
        'coingecko'                as source,
        cg.price_usd * cg.circulating_supply as peg_value_usd,
        cg.circulating_supply      as peg_supply_native
    from {{ ref('vw_coingecko_daily_token_observations_by_chain') }} cg
    inner join (
        {{ get_stablecoin_contracts('ethereum') }}
    ) u
        on lower(cg.contract_address) = u.contract_address
    where cg.chain = 'ethereum'
      and cg.price_date >= dateadd('day', -30, current_date)
      and cg.circulating_supply is not null
),

hub_value as (
    -- Phase 1 stub: hub-side supply per (chain, contract) is not yet available
    -- as a unified nextgen surface. When Phase 1.X stablecoin supply cube lands,
    -- swap this CTE to read from CORE.METRICS.DAILY_STABLECOIN_SUPPLY directly.
    -- For Phase 1 the comparison emits NULL on hub_value → status='info'.
    select
        cast(null as date)    as block_date,
        cast(null as varchar) as chain,
        cast(null as varchar) as contract_address,
        cast(null as float)   as hub_value_usd
    where 1 = 0
)

select
    c.block_date,
    c.chain,
    c.contract_address,
    c.source,
    c.peg_value_usd,
    h.hub_value_usd,
    -- NULL-propagating arithmetic — preserves the (peg, hub) presence semantic.
    -- If either side is NULL, abs_diff + rel_diff become NULL → status='info' in
    -- agg_external_peg_summary. Asymmetric coalesce (PR #4447 bug shape) would
    -- emit abs(0 - hub_value_usd) = abs(hub_value_usd) when peg is absent — false
    -- drift. Phase 1 had hub always NULL via stub, masking the bug; Phase 2 will
    -- populate hub_value_usd and the asymmetric form would have surfaced as
    -- false drift on every missing-peg row.
    abs(c.peg_value_usd - h.hub_value_usd) as abs_diff,
    abs(c.peg_value_usd - h.hub_value_usd)
        / nullif(greatest(abs(c.peg_value_usd), abs(h.hub_value_usd)), 0)
        as rel_diff,
    -- Row-presence vs value-divergence separation (mirrors sibling
    -- `vw_migration_validation_parity_cube_diff` join_state pattern from PR #4447).
    -- Phase 1: every row resolves to 'hub_missing' because the hub_value CTE
    -- returns 0 rows. Phase 2: differentiation becomes meaningful when hub_value
    -- populates from CORE.METRICS.DAILY_STABLECOIN_SUPPLY (or equivalent).
    case
        when c.peg_value_usd is null and h.hub_value_usd is null then 'missing_both'
        when h.hub_value_usd is null                              then 'hub_missing'
        when c.peg_value_usd is null                              then 'external_peg_missing'
        else 'joint'
    end as join_state
from coingecko c
left join hub_value h
    on  c.block_date = h.block_date
    and c.chain = h.chain
    and c.contract_address = h.contract_address
