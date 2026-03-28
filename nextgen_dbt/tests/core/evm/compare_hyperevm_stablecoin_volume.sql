{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'hyperevm'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_LARGE',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (HyperEVM stablecoins) and legacy
    fact_hyperevm_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb',
    '0xb88339cb7199b77e23db6e890353e22632ba630f',
    '0x111111a1a0667d36bd57c0a9f569b98057111111',
    '0x02c6a2fa58cc01a18b8d9e00ea48d65e4df26c70',
    '0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34',
    '0xb50a96253abdf803d85efcdce07ad8becbc52bd5',
    '0xca79db4b49f608ef54a5cb813fbed3a6387bc645'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'hyperevm'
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
    from {{ source('LEGACY_PROD', 'fact_hyperevm_stablecoin_metrics_all') }}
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
