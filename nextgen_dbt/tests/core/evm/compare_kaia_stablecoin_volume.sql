{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'kaia'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Kaia stablecoins) and legacy
    fact_kaia_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0x608792deb376cce1c9fa4d0e6b7b44f507cffa6a',
    '0xe2053bcf56d2030d2470fb454574237cf9ee3d4b',
    '0x5c13e303a62fc5dedf5b52d66873f2e59fedadc2',
    '0x9025095263d1e548dc890a7589a4c78038ac40ab',
    '0xd077a400968890eacc75cdc901f0356c943e4fdb'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'kaia'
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
    from {{ source('LEGACY_PROD', 'fact_kaia_stablecoin_metrics_all') }}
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
