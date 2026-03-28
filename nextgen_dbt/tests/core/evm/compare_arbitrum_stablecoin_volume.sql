{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'arbitrum'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_XL',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Arbitrum stablecoins) and legacy
    fact_arbitrum_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0xaf88d065e77c8cc2239327c5edb3a432268e5831',
    '0xda10009cbd5d07dd0cecc66161fc93d7c9000da1',
    '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8',
    '0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9',
    '0x35e050d3c0ec2d29d269a8ecea763a183bdf9a9d',
    '0x35f1c5cb7fb977e669fd244c567da99d8a3a6850',
    '0xf3527ef8de265eaa3716fb312c12847bfba66cef',
    '0x4d15a3a2286d883af0aa1b3f21367843fac63e07',
    '0x17fc002b466eec40dae837fc4be5c67993ddbd6f',
    '0x7dff72693f6a4149b17e7c6314655f6a9f7c8b33',
    '0x6a7661795c374c0bfc635934efaddff3a7ee23b6',
    '0x498bf2b1e120fed3ad3d42ea2165e9b73f99c1e5',
    '0x680447595e8b7b3aa1b43beb9f6098c79ac2ab3f',
    '0xa970af1a584579b618be4d69ad6f73459d112f95',
    '0xfea7a6a0b346362bf88a9e4a88416b77a57d6c2a',
    '0xa6525ae43edcd03dc08e775774dcabd3bb925872',
    '0x46850ad61c2b7d64d08c9c754f45254596696984',
    '0x0a1a1a107e45b7ced86833863f482bc5f4ed82ef',
    '0xfeb26f0943c3885b2cb85a9f933975356c81c33d',
    '0xb9e4765bce2609bc1949592059b17ea72fee6c6a',
    '0x8c213ee79581ff4984583c6a801e5263418c4b86',
    '0x76ce01f0ef25aa66cc5f1e546a005e4a63b25609',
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
    where chain = 'arbitrum'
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
    from {{ source('LEGACY_PROD', 'fact_arbitrum_stablecoin_metrics_all') }}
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
