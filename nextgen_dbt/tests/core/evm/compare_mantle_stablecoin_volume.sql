{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'mantle'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
        severity='warn'
    )
}}

{# Mantle stablecoin contract addresses on Mantle chain.
   Source: protocol_contracts_seed.csv (asset_class='stablecoin' AND chain='mantle' AND is_current=true).
   Five contracts as of 2026-04-29: USDC, USDT, AUSD, USDe, USDY.
   Keep this list in sync when new Mantle stablecoins are seeded — otherwise
   a 6th contract slips through legacy comparison silently. #}
{% set stablecoin_contracts = [
    '0x09bc4e0d864854c6afb6eb9a9cdf58ac190d0df9',
    '0x201eba5cc46d216ce6dc03f6a759e8e766e956ae',
    '0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34',
    '0x00000000efe302beaa2b3e6e1b18d08d69a9012a',
    '0x5be26527e817998a7206475496fde1e68957c5a6'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'mantle'
      and contract_address in ({{ "'" ~ stablecoin_contracts | join("', '") ~ "'" }})
      and transfer_category = 'transfer'
      and block_date >= dateadd(day, -3, current_date())
    group by 1, 2
),

legacy_daily as (
    select
        date as block_date,
        contract_address,
        sum(stablecoin_transfer_volume) as total_volume_usd,
        sum(stablecoin_daily_txns) as total_txn_count
    from {{ source('LEGACY_PROD', 'fact_mantle_stablecoin_metrics_all') }}
    where date >= dateadd(day, -3, current_date())
    group by 1, 2
),

comparison as (
    select
        coalesce(n.block_date, l.block_date) as block_date,
        coalesce(n.contract_address, l.contract_address) as contract_address,
        coalesce(n.total_volume_usd, 0) as nextgen_volume,
        coalesce(l.total_volume_usd, 0) as legacy_volume,
        coalesce(n.total_txn_count, 0) as nextgen_txns,
        coalesce(l.total_txn_count, 0) as legacy_txns,
        abs(coalesce(n.total_volume_usd, 0) - coalesce(l.total_volume_usd, 0)) as volume_diff,
        abs(coalesce(n.total_txn_count, 0) - coalesce(l.total_txn_count, 0)) as txn_diff,
        {# Zero-floor guard: when nextgen drops to 0 on a day legacy reports real
           volume (>$1k threshold to ignore noise on inactive contracts), surface
           it as a separate row signature so reviewers don't write off the warn
           as small-volume drift. Driven by the Mantle USDC/USDT 4-27/28 price-feed
           gap pattern (artemis-xyz/dbt#4093) — when CG metadata gaps cascade to
           NULL amount_usd, nextgen reports 0 while legacy reports real flows. #}
        case
            when coalesce(n.total_volume_usd, 0) = 0
                 and coalesce(l.total_volume_usd, 0) > 1000
                then true
            else false
        end as nextgen_zero_legacy_nonzero
    from nextgen_daily n
    full outer join legacy_daily l
        on n.block_date = l.block_date
        and n.contract_address = l.contract_address
)

select *
from comparison
where volume_diff > 0.01
   or txn_diff > 0
   or nextgen_zero_legacy_nonzero
order by block_date, contract_address
