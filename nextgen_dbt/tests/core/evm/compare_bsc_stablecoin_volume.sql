{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'bsc'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_XL',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (BSC stablecoins) and legacy
    fact_bsc_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0x55d398326f99059ff775485246999027b3197955',
    '0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d',
    '0x1af3f329e8be154074d8769d1ffa4ee058b1dbc3',
    '0xe9e7cea3dedca5984780bafc599bd69add087d56',
    '0xc5f0f7b66764f6ec8c8dff7ba683102295e16409',
    '0xf3527ef8de265eaa3716fb312c12847bfba66cef',
    '0x40af3827f39d0eacbf4a168f8d4ee67c121d11c9',
    '0x90c97f71e18723b0cf0dfa30ee176ab653e89f40',
    '0x9356086146be5158e98ad827e21b5cf944699894',
    '0x2f29bc0ffaf9bff337b31cbe6cb5fb3bf12e5840',
    '0x5a110fc00474038f6c02e89c707d638602ea44b5',
    '0xe2fb3f127f5450dee44afe054385d74c392bdef4',
    '0x0782b6d8c4551b9760e74c0545a9bcd90bdc41e5',
    '0x392004bee213f1ff580c867359c246924f21e6ad',
    '0xa40640458fbc27b6eefedea1e9c9e17d4cee7a21',
    '0x66207e39bb77e6b99aab56795c7c340c08520d83',
    '0xc1fdbed7dac39cae2ccc0748f7a80dc446f6a594',
    '0x649a2da7b28e0d54c13d5eff95d3a660652742cc',
    '0x8d0d000ee44948fc98c9b98a4fa4921476f08b0d',
    '0xf81ac2e1a0373dde1bce01e2fe694a9b7e3bfcb9',
    '0x8d0ffa28f221eb5735bc71d3a0da67ee5bc821311',
    '0x2d5bdc96d9c8aabbdb38c9a27398513e7e5ef84f',
    '0x14d72634328c4d03bba184a48081df65f1911279',
    '0xaf44a1e76f56ee12adbb7ba8acd3cbd474888122',
    '0x1f8955e640cbd9abc3c3bb408c9e2e1f5f20dfe6',
    '0xb3b02e4a9fb2bd28cc2ff97b0ab3f6b3ec1ee9d2'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'bsc'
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
    from {{ source('LEGACY_PROD', 'fact_bsc_stablecoin_metrics_all') }}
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
