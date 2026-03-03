{{
    config(
        materialized='table',
        snowflake_warehouse='FLUID',
    )
}}

/*
    Fluid DEX Pool Configurations

    Parses pool data extracted via RPC from DexReservesResolver.getAllPools()
    and DexResolver.getDexConfigs() across 5 chains.

    Key fields:
    - fee: Pool swap fee in parts per million (e.g. 150 = 0.015%)
    - revenue_cut: Protocol's share of fees in percent (e.g. 25 = 25%)

    Fee calculation for swaps:
      swap_fee = amountIn * fee / 1,000,000
      protocol_revenue = swap_fee * revenue_cut / 100
      lp_fee = swap_fee - protocol_revenue
*/

with raw as (
    select
        f.value:chain::string as chain,
        lower(f.value:pool_address::string) as pool_address,
        lower(f.value:token0::string) as token0,
        lower(f.value:token1::string) as token1,
        f.value:fee::number as fee,
        f.value:revenue_cut::number as revenue_cut
    from {{ source('PROD_LANDING', 'raw_fluid_dex_pools') }},
    lateral flatten(input => parse_json(source_json)) f
    qualify row_number() over (
        partition by f.value:chain::string, f.value:pool_address::string
        order by extraction_date desc
    ) = 1
)

select
    chain,
    pool_address,
    token0,
    token1,
    fee,
    revenue_cut,
    fee / 1000000.0 as fee_pct,
    fee / 1000000.0 * revenue_cut / 100.0 as revenue_pct
from raw
