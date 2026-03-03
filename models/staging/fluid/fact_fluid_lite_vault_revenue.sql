{{
    config(
        materialized='table',
        snowflake_warehouse='FLUID',
    )
}}

/*
    Fluid Lite Vault (iETHv2) Revenue

    The iETHv2 vault is a managed stETH yield vault with:
      - 20% performance fee on yield generated
      - 0.05% exit fee on withdrawals
    All fees go to treasury. Revenue is denominated in stETH.

    The revenue() view returns a cumulative uint256 accumulator in stETH wei.
    Daily revenue = delta in accumulator * stETH price.

    Uses greatest(..., 0) to clip negatives when revenue is collected/reset.

    Live since 2023-02-13, Ethereum only.
*/

with steth_prices as (
    {{ get_coingecko_price_with_latest('staked-ether') }}
)

, raw_data as (
    select
        source_json
    from {{ source('PROD_LANDING', 'raw_fluid_lite_vault_data') }}
    where extraction_date = (
        select max(extraction_date)
        from {{ source('PROD_LANDING', 'raw_fluid_lite_vault_data') }}
    )
)

, parsed as (
    select
        f.value:date::date as date,
        f.value:chain::string as chain,
        f.value:revenue_accumulator::number as revenue_accumulator
    from raw_data,
    lateral flatten(input => parse_json(source_json)) f
)

, with_prev as (
    select
        date,
        chain,
        revenue_accumulator,
        lag(revenue_accumulator) over (partition by chain order by date) as prev_revenue_accumulator
    from parsed
)

select
    date,
    chain,
    revenue_accumulator,
    prev_revenue_accumulator,
    greatest(
        (revenue_accumulator - coalesce(prev_revenue_accumulator, revenue_accumulator))
        / 1e18 * coalesce(p.price, 0)
    , 0) as lite_vault_revenue_usd
from with_prev
left join steth_prices p using (date)
where prev_revenue_accumulator is not null
