{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'avalanche'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_LARGE',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Avalanche stablecoins) and legacy
    fact_avalanche_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0xb97ef9ef8734c71904d8002f8b6bc66dd9c48a6e',
    '0xd586e7f844cea2f87f50152665bcbc2c279d8d70',
    '0xa7d7079b0fead91f3e65f86e8915cb59c1a4c664',
    '0x9702230a8ea53601f5cd2dc00fdbc13d4df4a8c7',
    '0xc7198437980c041c805a1edcba50c1ce5db95118',
    '0xc891eb4cbdeff6e073e859e987815ed1505c2acd',
    '0x00000000efe302beaa2b3e6e1b18d08d69a9012a',
    '0x1c20e891bab6b1727d14da358fae2984ed9b59eb',
    '0xd24c2ad096400b6fbcd2ad8b24e7acbc21a1da64',
    '0x130966628846bfd36ff31a822705796e8cb8c18d',
    '0x870fd36b3bf7f5abeeeea2c8d4abdf1dc4e33109d',
    '0xe08b4c1005603427420e64252a8b120cace4d122',
    '0x53fc82f14f009009b440a706e31c9021e1196a2f',
    '0xa5d465251fbcc907f5dd6bb2145488dfc6a2627b',
    '0x7f4546ef315efc65336187fe3765ea779ac90183',
    '0x180af87b47bf272b2df59dccf2d76a6eafa625bf',
    '0x24de8771bc5ddb3362db529fc3358f2df3a0e346',
    '0xb2f85b7ab3c2b6f62df06de6ae7d09c010a5096e',
    '0xf9fb20b8e097904f0ab7d12e9dbee88f2dcd0f16'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'avalanche'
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
    from {{ source('LEGACY_PROD', 'fact_avalanche_stablecoin_metrics_all') }}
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
