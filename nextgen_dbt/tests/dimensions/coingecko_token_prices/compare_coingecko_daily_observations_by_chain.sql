{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_coingecko'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXT_GEN_XL',
        severity='warn'
    )
}}

{#
    Layer B drift test — nextgen `vw_coingecko_daily_token_observations_by_chain`
    vs the legacy pricing contract exposed by
    `macros/coingecko/get_coingecko_prices_on_chains.sql` (lines 93-139) and
    its single-chain sibling `get_multiple_coingecko_price_with_latest`
    (lines 61-91).

    See by-id test's header for why we source the underlying legacy table
    rather than invoke the root-project macro.

    Scope:
      - 30-day historical lookback (F7).
      - Excludes today + yesterday (legacy realtime boundary).
      - Tolerance: 0.001 USD OR 0.1% relative.
      - Chain set: top EVM + Solana + a couple of L2s. Native-only tokens
        are out of scope (F3 — they don't land in the by-chain view).

    Gated by `run_legacy_comparison: true`. Severity warn.
#}

{% set target_chains = [
    'ethereum',
    'bsc',
    'polygon',
    'arbitrum',
    'optimism',
    'base',
    'avalanche',
    'solana'
] %}

with legacy as (
    -- Mirrors historical branch of get_coingecko_prices_on_chains
    -- (macros/coingecko/get_coingecko_price_with_latest.sql, lines 97-113).
    select
        p.date,
        m.chain,
        lower(m.contract_address) as contract_address,
        m.symbol,
        m.decimals,
        p.shifted_token_price_usd as legacy_price
    from {{ source('LEGACY_PROD', 'fact_coingecko_token_date_adjusted_gold') }} p
    inner join {{ source('LEGACY_PROD', 'dim_coingecko_token_map') }} m
        on p.coingecko_id = m.coingecko_token_id
    where m.chain in (
            {%- for ch in target_chains -%}
            '{{ ch }}'{%- if not loop.last -%},{%- endif -%}
            {%- endfor -%}
        )
      and p.date >= current_date - 30
      and p.date < current_date - 1
),

nextgen as (
    select
        price_date as date,
        chain,
        lower(contract_address) as contract_address,
        price_usd as nextgen_price
    from {{ ref('vw_coingecko_daily_token_observations_by_chain') }}
    where chain in (
            {%- for ch in target_chains -%}
            '{{ ch }}'{%- if not loop.last -%},{%- endif -%}
            {%- endfor -%}
        )
      and price_date >= current_date - 30
      and price_date < current_date - 1
),

paired as (
    select
        coalesce(l.date, n.date) as date,
        coalesce(l.chain, n.chain) as chain,
        coalesce(l.contract_address, n.contract_address) as contract_address,
        l.legacy_price,
        n.nextgen_price,
        case
            when l.legacy_price is null or n.nextgen_price is null then null
            else abs(l.legacy_price - n.nextgen_price)
        end as abs_diff,
        case
            when l.legacy_price is null or n.nextgen_price is null then null
            when greatest(l.legacy_price, n.nextgen_price) = 0 then 0
            else abs(l.legacy_price - n.nextgen_price)
                 / greatest(l.legacy_price, n.nextgen_price)
        end as rel_diff
    from legacy l
    full outer join nextgen n
        on l.date = n.date
       and l.chain = n.chain
       and l.contract_address = n.contract_address
)

select *
from paired
where legacy_price is null
   or nextgen_price is null
   or (abs_diff > 0.001 and rel_diff > 0.001)
