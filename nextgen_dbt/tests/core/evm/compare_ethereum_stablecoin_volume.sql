{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'ethereum'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_XL',
        severity='warn'
    )
}}

{#
    Aggregate comparison: nextgen token_transfers stablecoin volume vs legacy stablecoin_metrics_all.

    Compares daily total transfer volume and transaction count per contract_address
    between nextgen fact_evm_token_transfers (Ethereum stablecoins) and legacy
    fact_ethereum_stablecoin_metrics_all.

    Uses tolerance-based comparison (0.01 USD / 0 txn count) since pricing sources
    may differ slightly between pipelines.

    Returns rows where daily aggregates diverge beyond tolerance.
#}

{% set stablecoin_contracts = [
    '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48',
    '0x6b175474e89094c44da98b954eedeac495271d0f',
    '0xdac17f958d2ee523a2206206994597c13d831ec7',
    '0x4fabb145d64652a948d72533023f6e7a623c7c53',
    '0x4c9edd5852cd905f086c759e8383e09bff1e68b3',
    '0x6c3ea9036406852006290770bedfcaba0e23a0e8',
    '0x1abaea1f7c830bd89acc67ec4af516284b1bc33c',
    '0x8e870d67f660d95d5be530380d0ec0bd388289e1',
    '0x00000000efe302beaa2b3e6e1b18d08d69a9012a',
    '0xdc035d45d973e3ec169d2276ddab16f1e407384f',
    '0xc5f0f7b66764f6ec8c8dff7ba683102295e16409',
    '0x96f6ef951840721adbf46ac996b59e0235cb985c',
    '0x73a15fed60bf67631dc6cd7bc5b6e8da8190acf5',
    '0xf3527ef8de265eaa3716fb312c12847bfba66cef',
    '0x66a1e37c9b0eaddca17d3662d6c05f4decf3e110',
    '0x0000000000085d4780b73119b644ae5ecd22b376',
    '0x853d955acef822db058eb8505911ed77f175b99e',
    '0x8292bb45bf1ee4d140127049757c2e0ff06317ed',
    '0x8a60e489004ca22d775c5f2c657598278d17d9c2',
    '0x15700b564ca08d9439c58ca5053166e8317aa138',
    '0x40d16fc0246ad3160ccc09b8d0d3a2cd28ae6c2f',
    '0x865377367054516e17014ccded1e7d814edc9ce4',
    '0xa474ffb4af6b0a91331c084e1aebae6ad535e6f3',
    '0xa469b7ee9ee773642b3e93e842e5d9b5baa10067',
    '0xc139190f447e929f090edeb554d95abb8b18ac1c',
    '0xf939e0a03fb07f59a73314e73794be0e57ac1b4e',
    '0x056fd409e1d7a124bd7017459dfea2f387b6d5cd',
    '0x57ab1ec28d129707052df4df418d58a2d46d5f51',
    '0x3d7975eccfc61a2102b08925cbba0a4d4dbb6555',
    '0xcacd6fd266af91b8aed52accc382b4e165586e29',
    '0x99d8a9c45b2eca8864373a26d1459e3dff1e17f3',
    '0xda67b4284609d2d48e5d10cfac411572727dc1ed',
    '0x0d86883faf4ffd7aeb116390af37746f45b6f378',
    '0xe343167631d89b6ffc58b88d6b7fb0228795491d',
    '0x0000206329b97db379d5e1bf586bbdb969c63274',
    '0x085780639cc2cacd35e474e71f4d000e2405d8f6',
    '0xc581b735a1688071a1746c968e0798d642ede491',
    '0xa40640458fbc27b6eefedea1e9c9e17d4cee7a21',
    '0x5f98805a4e8be255a32880fdec7f6728c6568ba0',
    '0xb01dd87b29d187f3e3a4bf6cdaebfb97f3d9ab98',
    '0xdb25f211ab05b1c97d595516f45794528a807ad8',
    '0x1a7e4e63778b4f12a199c062f3efdd288afcbce8',
    '0x998ffe1e43facffb941dc337dd0468d52ba5b48a',
    '0x2c537e5624e4af88a7ae4060c022609376c8d0eb',
    '0x7c1156e515aa1a2e851674120074968c905aaf37',
    '0xfa2b947eec368f42195f24f36d2af29f7c24cec2',
    '0x8d0d000ee44948fc98c9b98a4fa4921476f08b0d',
    '0x7712c34205737192402172409a8f7ccef8aa2aec',
    '0x6a9da2d710bb9b700acde7cb81f10f1ff8c89041',
    '0x70e8de73ce538da2beed35d14187f6959a8eca96',
    '0xc08e7e23c235073c6807c2efe7021304cb7c2815',
    '0x5f7827fdeb7c20b443265fc2f40845b715385ff2',
    '0xc08512927d12348f6620a698105e1baac6ecd911',
    '0xaca92e438df0b2401ff60da7e4337b687a2435da',
    '0x136471a34f6ef19fe571effc1ca711fdb8e49f2b',
    '0x1fecf3d9d4fee7f2c02917a66028a48c6706c179',
    '0x3ddc84940ab509c11b20b76b466933f40b750dc9',
    '0x6a7c6aa2b8b8a6a891de552bdeffa87c3f53bd46',
    '0x1b19c19393e2d034d8ff31ff34c81252fcbbee92',
    '0xe86845788d6e3e5c2393ade1a051ae617d974c09',
    '0x48ab4e39ac59f4e88974804b04a991b3a402717f',
    '0x8c213ee79581ff4984583c6a801e5263418c4b86',
    '0x2255718832bc9fd3be1caf75084f4803da14ff01',
    '0x6fa0be17e4bea2fcfa22ef89bf8ac9aab0ab0fc9',
    '0x866a2bf4e572cbcf37d5071a7a58503bfb36be1b',
    '0x5086bf358635b81d8c47c66d1c8b9e567db70c72',
    '0x8238884ec9668ef77b90c6dff4d1a9f4f4823bfe',
    '0xc83e27f270cce0a3a3a29521173a83f402c1768b',
    '0xace8e719899f6e91831b18ae746c9a965c2119f1',
    '0x5422374b27757da72d5265cc745ea906e0446634',
    '0x8df723295214ea6f21026eeeb4382d475f146f9f',
    '0xf9fb20b8e097904f0ab7d12e9dbee88f2dcd0f16',
    '0x4f604735c1cf31399c6e711d5962b2b3e0225ad3',
    '0x7c135549504245b5eae64fc0e99fa5ebabb8e35d',
    '0x07041776f5007aca2a54844f50503a18a72a8b68'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = 'ethereum'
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
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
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
