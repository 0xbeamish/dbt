{{
    config(
        materialized='table',
        snowflake_warehouse='FLUID',
    )
}}

/*
    Fluid Vault T1 Revenue

    Vaults earn revenue through magnifier-based rate spreads between the vault
    layer and the liquidity layer. The "uncollected spread" is:
      - Supply side: totalSupplyLiquidity - totalSupplyVault (vault pays less to suppliers)
      - Borrow side: totalBorrowVault - totalBorrowLiquidity (vault charges more to borrowers)

    Daily revenue = change in uncollected spread from day to day.

    When rebalancers collect the spread (rare ~100 events total), the uncollected
    spread drops but the revenue was already recognized in prior days' deltas.

    Source: Dagster extraction calling VaultResolver.getVaultsEntireData() daily.
*/

{% set chains = ['ethereum', 'arbitrum', 'base'] %}

{% set wrapped_native = {
    'ethereum': '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2',
    'arbitrum': '0x82af49447d8a07e3bd95bd0d56f35241523fbab1',
    'base': '0x4200000000000000000000000000000000000006'
} %}

with raw_data as (
    select
        source_json,
        extraction_date
    from {{ source('PROD_LANDING', 'raw_fluid_vault_data') }}
)

, parsed_rows as (
    -- Handle both formats: array of objects (bulk extraction) and single objects (per-day extraction)
    select
        f.value:date::date as date,
        f.value:chain::string as chain,
        parse_json(f.value:vault_data::string) as vault_data_array,
        rd.extraction_date
    from raw_data rd,
    lateral flatten(input =>
        case
            when is_array(parse_json(rd.source_json)) then parse_json(rd.source_json)
            else array_construct(parse_json(rd.source_json))
        end
    ) f
    qualify row_number() over (partition by f.value:date::date, f.value:chain::string order by rd.extraction_date desc) = 1
)

, parsed_vaults as (
    select
        pr.date,
        pr.chain,
        lower(v.value:vault_address::string) as vault_address,
        lower(v.value:supply_token::string) as supply_token,
        lower(v.value:borrow_token::string) as borrow_token,
        v.value:supply_decimals::number as supply_decimals,
        v.value:borrow_decimals::number as borrow_decimals,
        v.value:supply_rate_magnifier::number as supply_rate_magnifier,
        v.value:borrow_rate_magnifier::number as borrow_rate_magnifier,
        v.value:total_supply_vault::number as total_supply_vault,
        v.value:total_borrow_vault::number as total_borrow_vault,
        v.value:total_supply_liquidity_or_dex::number as total_supply_liquidity,
        v.value:total_borrow_liquidity_or_dex::number as total_borrow_liquidity
    from parsed_rows pr,
    lateral flatten(input => pr.vault_data_array) v
)

, daily_spreads as (
    select
        date,
        chain,
        vault_address,
        supply_token,
        borrow_token,
        supply_decimals,
        borrow_decimals,
        supply_rate_magnifier,
        borrow_rate_magnifier,
        total_supply_vault,
        total_borrow_vault,
        total_supply_liquidity,
        total_borrow_liquidity,
        -- Uncollected supply-side spread (liquidity > vault = protocol profit)
        greatest(total_supply_liquidity - total_supply_vault, 0) as uncollected_supply_spread,
        -- Uncollected borrow-side spread (vault > liquidity = protocol profit)
        greatest(total_borrow_vault - total_borrow_liquidity, 0) as uncollected_borrow_spread
    from parsed_vaults
)

, with_prev_day as (
    select
        ds.*,
        lag(ds.uncollected_supply_spread) over (
            partition by ds.chain, ds.vault_address order by ds.date
        ) as prev_supply_spread,
        lag(ds.uncollected_borrow_spread) over (
            partition by ds.chain, ds.vault_address order by ds.date
        ) as prev_borrow_spread
    from daily_spreads ds
)

-- Map native ETH sentinel to wrapped native for price lookups
, with_price_tokens as (
    select
        *,
        case
            when supply_token = '0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
            then case chain
                {% for c, wrapped in wrapped_native.items() %}
                when '{{ c }}' then '{{ wrapped }}'
                {% endfor %}
            end
            else supply_token
        end as supply_token_for_price,
        case
            when borrow_token = '0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'
            then case chain
                {% for c, wrapped in wrapped_native.items() %}
                when '{{ c }}' then '{{ wrapped }}'
                {% endfor %}
            end
            else borrow_token
        end as borrow_token_for_price
    from with_prev_day
    where prev_supply_spread is not null
)

, prices as (
    {{ get_daily_token_prices_for_multiple_chains(chains) }}
)

select
    v.date,
    v.chain,
    v.vault_address,
    v.supply_token,
    v.borrow_token,
    v.supply_decimals,
    v.borrow_decimals,
    v.supply_rate_magnifier,
    v.borrow_rate_magnifier,
    v.uncollected_supply_spread,
    v.uncollected_borrow_spread,

    -- Daily delta in spread (clipped to 0; negative = rebalancer collected)
    greatest(v.uncollected_supply_spread - v.prev_supply_spread, 0) as daily_supply_spread_delta,
    greatest(v.uncollected_borrow_spread - v.prev_borrow_spread, 0) as daily_borrow_spread_delta,

    -- USD revenue
    greatest(v.uncollected_supply_spread - v.prev_supply_spread, 0)
        / pow(10, v.supply_decimals)
        * coalesce(p_supply.price, 0) as supply_revenue_usd,

    greatest(v.uncollected_borrow_spread - v.prev_borrow_spread, 0)
        / pow(10, v.borrow_decimals)
        * coalesce(p_borrow.price, 0) as borrow_revenue_usd,

    greatest(v.uncollected_supply_spread - v.prev_supply_spread, 0)
        / pow(10, v.supply_decimals)
        * coalesce(p_supply.price, 0)
    + greatest(v.uncollected_borrow_spread - v.prev_borrow_spread, 0)
        / pow(10, v.borrow_decimals)
        * coalesce(p_borrow.price, 0) as vault_revenue_usd

from with_price_tokens v
left join prices p_supply
    on v.chain = p_supply.chain
    and v.date = p_supply.date
    and lower(v.supply_token_for_price) = lower(p_supply.contract_address)
left join prices p_borrow
    on v.chain = p_borrow.chain
    and v.date = p_borrow.date
    and lower(v.borrow_token_for_price) = lower(p_borrow.contract_address)
