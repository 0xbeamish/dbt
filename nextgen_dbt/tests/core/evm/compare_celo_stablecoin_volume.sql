{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'celo'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_LARGE',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Celo stablecoins) and legacy
    fact_celo_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0xceba9300f2b948710d2653dd7b07f33a8b32118c',
    '0x48065fbbbe25f71c9282ddf5e1cd6d6a887483d5e',
    '0xd8763cba276a3738e6de85b4b3bf5fded6d6ca73',
    '0xe8537a3d056da446677b9e9d6c5db704eaab4787',
    '0x4f604735c1cf31399c6e711d5962b2b3e0225ad3',
    '0x765de816845861e75a25fca122bb6898b8b1282a',
    '0x456a3d042c0dbd3db53d5489e98dfb038553b0d0',
    '0xfaea5f3404bba20d3cc2f8c4b0a888f55a3c7313',
    '0x105d4a9306d2e55a71d2eb95b81553ae1dc20d7b',
    '0xc45ecf20f3cd864b32d9794d6f76814ae8892e20',
    '0xe2702bd97ee33c88c8f6f92da3b733608aa76f71',
    '0xb55a79f398e759e43c95b979163f30ec87ee131d',
    '0xccf663b1ff11028f0b19058d0f7b674004a40746',
    '0x7175504c455076f15c04a2f90a8e352281f492f9',
    '0xff4ab19391af240c311c54200a492233052b6325',
    '0x4c35853a3b4e647fd266f4de678dcc8fec410bf6',
    '0x27e8c820d05aea8824b1ac35116f63f9833b54c8'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'celo'
      and contract_address in ({{ "'" ~ stablecoin_contracts | join("', '") ~ "'" }})
      and transfer_category = 'transfer'  {# legacy excludes mints/burns from transfer_volume #}
      and block_date >= dateadd(day, -3, current_date())
    group by 1, 2
),

legacy_daily as (
    select
        date as block_date,
        contract_address,
        sum(stablecoin_transfer_volume) as total_volume_usd,
        sum(stablecoin_daily_txns) as total_txn_count
    from {{ source('LEGACY_PROD', 'fact_celo_stablecoin_metrics_all') }}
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
        abs(coalesce(n.total_txn_count, 0) - coalesce(l.total_txn_count, 0)) as txn_diff
    from nextgen_daily n
    full outer join legacy_daily l
        on n.block_date = l.block_date
        and n.contract_address = l.contract_address
)

select *
from comparison
where volume_diff > 0.01
   or txn_diff > 0
order by block_date, contract_address
