{{
    config(
        materialized='incremental',
        unique_key=['chain', 'tx_hash', 'event_index'],
        incremental_strategy='merge',
        snowflake_warehouse='FLUID',
    )
}}

/*
    Fluid DEX Swap Events

    Decodes Swap(bool swap0to1, uint256 amountIn, uint256 amountOut, address to)
    events from Fluid DEX pools across 5 chains.

    Joins to:
    - dim_fluid_dex_pools for pool metadata (token0, token1)
    - dim_fluid_dex_pool_fee_history for historically-accurate fee rates
    - prices for USD conversion

    Fee math:
      swap_fee = amountIn_usd * fee / 1,000,000
      protocol_revenue = swap_fee * revenue_cut / 100
      lp_fee = swap_fee - protocol_revenue
*/

{% set chains = ['ethereum', 'arbitrum', 'base', 'polygon', 'plasma'] %}

-- Wrapped native token addresses per chain, used to price native ETH/POL (0xeeee...)
{% set wrapped_native = {
    'ethereum': '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2',
    'arbitrum': '0x82af49447d8a07e3bd95bd0d56f35241523fbab1',
    'base': '0x4200000000000000000000000000000000000006',
    'polygon': '0x0d500b1d8e8ef31e21c99d1db9a6444d3adf1270',
    'plasma': '0x9895d81bb462a195b4922ed7de0e3acd007c32cb'
} %}

with pools as (
    select chain, pool_address, token0, token1
    from {{ ref('dim_fluid_dex_pools') }}
)

, fee_history as (
    select chain, pool_address, fee, revenue_cut, effective_from, effective_to
    from {{ ref('dim_fluid_dex_pool_fee_history') }}
)

, prices as (
    {{ get_daily_token_prices_for_multiple_chains(chains) }}
)

{% for chain in chains %}
, {{ chain }}_swaps as (
    select
        '{{ chain }}' as chain,
        block_timestamp,
        block_timestamp::date as date,
        transaction_hash,
        event_index,
        lower(contract_address) as pool_address,
        decoded_log:swap0to1::boolean as swap0to1,
        decoded_log:amountIn::number as amount_in_raw,
        decoded_log:amountOut::number as amount_out_raw,
        decoded_log:to::string as recipient
    from {{ ref('fact_' ~ chain ~ '_decoded_events') }}
    where event_name = 'Swap'
    and decoded_log_status = true
    and lower(contract_address) in (select pool_address from pools where chain = '{{ chain }}')
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }} where chain = '{{ chain }}')
    {% else %}
        and block_timestamp >= '2024-06-01'
    {% endif %}
)
{% endfor %}

, all_swaps as (
    {% for chain in chains %}
    select * from {{ chain }}_swaps
    {% if not loop.last %} union all {% endif %}
    {% endfor %}
)

, swaps_with_metadata as (
    select
        s.chain,
        s.date,
        s.block_timestamp,
        s.transaction_hash,
        s.event_index,
        s.pool_address,
        s.swap0to1,
        s.amount_in_raw,
        s.amount_out_raw,
        s.recipient,

        -- Pool tokens (positional — standard DEX convention)
        p.token0,
        p.token1,

        -- Directional tokens (Fluid-specific)
        case when s.swap0to1 then p.token0 else p.token1 end as token_in,
        case when s.swap0to1 then p.token1 else p.token0 end as token_out,

        -- Fee from history SCD (timestamp-precise)
        coalesce(fh.fee, 0) as fee_rate,
        coalesce(fh.revenue_cut, 0) as revenue_cut,

        -- Map native ETH sentinel (0xeeee...) to wrapped native for price lookups
        case
            when lower(case when s.swap0to1 then p.token0 else p.token1 end) = '0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
            then case s.chain
                {% for chain in chains %}
                when '{{ chain }}' then '{{ wrapped_native[chain] }}'
                {% endfor %}
            end
            else case when s.swap0to1 then p.token0 else p.token1 end
        end as token_in_for_price,
        case
            when lower(case when s.swap0to1 then p.token1 else p.token0 end) = '0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
            then case s.chain
                {% for chain in chains %}
                when '{{ chain }}' then '{{ wrapped_native[chain] }}'
                {% endfor %}
            end
            else case when s.swap0to1 then p.token1 else p.token0 end
        end as token_out_for_price

    from all_swaps s
    inner join pools p
        on s.chain = p.chain
        and s.pool_address = p.pool_address
    left join fee_history fh
        on s.chain = fh.chain
        and s.pool_address = fh.pool_address
        and s.block_timestamp >= fh.effective_from
        and (s.block_timestamp < fh.effective_to or fh.effective_to is null)
)

select
    -- Standardized DEX trade columns
    'fluid' as app,
    'v1' as version,
    'DeFi' as category,
    s.chain,
    s.date,
    s.block_timestamp,
    s.transaction_hash as tx_hash,
    s.event_index,
    s.recipient,
    s.pool_address as pool,

    -- Pool tokens (positional)
    s.token0 as token_0,
    p_t0.symbol as token_0_symbol,
    s.token1 as token_1,
    p_t1.symbol as token_1_symbol,

    -- Directional swap info
    s.swap0to1,
    s.token_in,
    s.token_out,
    s.amount_in_raw,
    s.amount_out_raw,

    -- Native amounts
    s.amount_in_raw / pow(10, coalesce(p_in.decimals, 18)) as amount_in_native,
    s.amount_out_raw / pow(10, coalesce(p_out.decimals, 18)) as amount_out_native,

    -- USD amounts
    s.amount_in_raw / pow(10, coalesce(p_in.decimals, 18)) * coalesce(p_in.price, 0) as amount_in_usd,
    s.amount_out_raw / pow(10, coalesce(p_out.decimals, 18)) * coalesce(p_out.price, 0) as amount_out_usd,

    -- Trading volume = amount_in in USD (standard convention)
    s.amount_in_raw / pow(10, coalesce(p_in.decimals, 18)) * coalesce(p_in.price, 0) as trading_volume,

    -- Fee calculations (fee is in parts per million)
    s.fee_rate,
    s.revenue_cut,
    s.fee_rate / 1000000.0 as fee_percent,
    s.amount_in_raw / pow(10, coalesce(p_in.decimals, 18)) * coalesce(p_in.price, 0)
        * s.fee_rate / 1000000.0 as trading_fees,
    s.amount_in_raw / pow(10, coalesce(p_in.decimals, 18)) * coalesce(p_in.price, 0)
        * s.fee_rate / 1000000.0 * s.revenue_cut / 100.0 as protocol_revenue,
    s.amount_in_raw / pow(10, coalesce(p_in.decimals, 18)) * coalesce(p_in.price, 0)
        * s.fee_rate / 1000000.0 * (100 - s.revenue_cut) / 100.0 as lp_fee

from swaps_with_metadata s
left join prices p_in
    on s.chain = p_in.chain
    and s.date = p_in.date
    and lower(s.token_in_for_price) = lower(p_in.contract_address)
left join prices p_out
    on s.chain = p_out.chain
    and s.date = p_out.date
    and lower(s.token_out_for_price) = lower(p_out.contract_address)
-- Token symbol lookups for token_0 and token_1 (positional)
left join prices p_t0
    on s.chain = p_t0.chain
    and s.date = p_t0.date
    and lower(
        case
            when lower(s.token0) = '0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
            then case s.chain
                {% for chain in chains %}
                when '{{ chain }}' then '{{ wrapped_native[chain] }}'
                {% endfor %}
            end
            else s.token0
        end
    ) = lower(p_t0.contract_address)
left join prices p_t1
    on s.chain = p_t1.chain
    and s.date = p_t1.date
    and lower(
        case
            when lower(s.token1) = '0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
            then case s.chain
                {% for chain in chains %}
                when '{{ chain }}' then '{{ wrapped_native[chain] }}'
                {% endfor %}
            end
            else s.token1
        end
    ) = lower(p_t1.contract_address)
{# Guarantee one row per (chain, tx_hash, event_index) — the merge unique_key.
   Upstream joins (fee_history SCD, prices) can occasionally fan out (e.g. mixed-case
   address in the prices view, fee-update event tied to a swap timestamp). The MERGE
   strategy crashes with Snowflake 100090 / 42P18 if the source has dup keys, so we
   collapse defensively here. Tie-break prefers the richer row: highest fee_rate,
   then non-null prices. #}
qualify row_number() over (
    partition by s.chain, s.transaction_hash, s.event_index
    order by s.fee_rate desc nulls last,
             coalesce(p_in.price, 0) desc nulls last,
             coalesce(p_out.price, 0) desc nulls last
) = 1
