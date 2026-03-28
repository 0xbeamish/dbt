{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'monad'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_LARGE',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Monad stablecoins) and legacy
    fact_monad_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0x754704bc059f8c67012fed69bc8a327a5aafb603',
    '0x00000000efe302beaa2b3e6e1b18d08d69a9012a',
    '0xe7cd86e13ac4309349f30b3435a9d337750fc82d',
    '0xfd44b35139ae53fff7d8f2a9869c503d987f00d1',
    '0x4917a5ec9fcb5e10f47cbb197abe6ab63be81fe8'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'monad'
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
    from {{ source('LEGACY_PROD', 'fact_monad_stablecoin_metrics_all') }}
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
