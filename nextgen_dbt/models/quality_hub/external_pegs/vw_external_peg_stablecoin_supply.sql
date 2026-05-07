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
    -- Do NOT coalesce hub_value_usd — let NULL propagate so rel_diff=NULL when hub is absent,
    -- which maps to status='info' in agg_external_peg_summary (Phase 1 stub path).
    abs(coalesce(c.peg_value_usd, 0) - h.hub_value_usd) as abs_diff,
    abs(coalesce(c.peg_value_usd, 0) - h.hub_value_usd)
        / nullif(greatest(abs(coalesce(c.peg_value_usd, 0)), abs(h.hub_value_usd)), 0)
        as rel_diff
from coingecko c
left join hub_value h
    on  c.block_date = h.block_date
    and c.chain = h.chain
    and c.contract_address = h.contract_address
