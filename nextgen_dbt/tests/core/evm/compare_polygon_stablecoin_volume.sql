{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'polygon'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_XL',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Polygon stablecoins) and legacy
    fact_polygon_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0x3c499c542cef5e3811e1192ce70d8cc03d5c3359',
    '0x2791bca1f2de4661ed88a30c99a7a9449aa84174',
    '0x8f3cf7ad23cd3cadbd9735aff958023239c6a063',
    '0xc2132d05d31c914a87c6611c10748aeb04b58e8f',
    '0x2e1ad108ff1d8c782fcbbb89aad783ac49586756',
    '0x45c32fa6df82ead1e2ef74d17b76547eddfaff89',
    '0x00000000efe302beaa2b3e6e1b18d08d69a9012a',
    '0xbc2b48bc930ddc4e5cfb2e87a45c379aab3aac5c',
    '0xc4ce1d6f5d98d65ee25cf85e9f2e9dcfee6cb5d6',
    '0x49a0400587a7f65072c87c4910449fdcc5c47242',
    '0x554cd6bdd03214b10aafa3e0d4d42de0c5d2937b',
    '0x649a2da7b28e0d54c13d5eff95d3a660652742cc',
    '0xe6a537a407488807f0bbeb0038b79004f19ddddfb',
    '0x2893ef551b6dd69f661ac00f11d93e5dc5dc0e99',
    '0xdc3326e71d45186f113a2f448984ca0e8d201995',
    '0x408a634b8a8f0de729b48574a3a7ec3fe820b00a',
    '0xba11c5effa33c4d6f8f593cfa394241cfe925811',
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
    where chain = 'polygon'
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
    from {{ source('LEGACY_PROD', 'fact_polygon_stablecoin_metrics_all') }}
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
