{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'base'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_XL',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Base stablecoins) and legacy
    fact_base_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0x833589fcd6edb6e08f4c7c32d4f71b54bda02913',
    '0x60a3e35cc302bfa44cb288bc5a4f316fdb1adb42',
    '0x50c5725949a6f0c72e6c4a641f24049a917db0cb',
    '0xd9aaec86b65d86f6a7b5b1b0c42ffa531710b6ca',
    '0x820c137fa70c8691f0e44dc420a5e53c168921dc',
    '0x4621b7a9c75199271f773ebd9a499dbd165c3191',
    '0x04d5ddf5f3a8939889f11e97f8c4bb48317f1938',
    '0x417ac0e078398c154edfadd9ef675d30be60af93',
    '0xca72827a3d211cfd8f6b00ac98824872b72cab49',
    '0xefb97aaf77993922ac4be4da8fbc9a2425322677',
    '0x18bc5bcc660cf2b9ce3cd51a404afe1a0cbd3c22',
    '0x5096b85ed11798fddcb8b5cb27c399c04689c435',
    '0x60cfc2b186a4cf647486e42c42b11cc6d571d1e4',
    '0x8c213ee79581ff4984583c6a801e5263418c4b86',
    '0x7d214438d0f27afccc23b3d1e1a53906ace5cfea',
    '0xad55aebc9b8c03fc43cd9f62260391c13c23e7c0',
    '0xfdcc3dd6671eab0709a4c0f3f53de9a333d80798',
    '0x4f604735c1cf31399c6e711d5962b2b3e0225ad3'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'base'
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
    from {{ source('LEGACY_PROD', 'fact_base_stablecoin_metrics_all') }}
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
