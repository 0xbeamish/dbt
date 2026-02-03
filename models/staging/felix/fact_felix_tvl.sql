{{ config(materialized="table", snowflake_warehouse="FELIX") }}

-- Felix TVL calculation using ERC4626 Deposit/Withdraw events from Morpho vaults
-- Based on DefiLlama's getMorphoVaultTvl methodology

with felix_vault_addresses as (
    select lower(address) as vault_address
    from values
        ('0x835febf893c6dddee5cf762b0f8e31c5b06938ab'),
        ('0xfc5126377f0efc0041c0969ef9ba903ce67d151e'),
        ('0x9c59a9389d8f72de2cdaf1126f36ea4790e2275e'),
        ('0x2900ABd73631b2f60747e687095537B673c06A76'),
        ('0x9896a8605763106e57A51aa0a97Fe8099E806bb3'),
        ('0x66c71204B70aE27BE6dC3eb41F9aF5868E68fDb6'),
        ('0x8A862fD6c12f9ad34C9c2ff45AB2b6712e8CEa27'),
        ('0x207ccaE51Ad2E1C240C4Ab4c94b670D438d2201C')
    as t(address)
),

-- ERC4626 Deposit event: topic0 = keccak256("Deposit(address,address,uint256,uint256)")
-- ERC4626 Withdraw event: topic0 = keccak256("Withdraw(address,address,address,uint256,uint256)")
raw_events as (
    select
        block_timestamp::date as event_date,
        lower(contract_address) as vault_address,
        topic_zero,
        -- For Deposit: data contains (assets, shares) - first 32 bytes is assets
        -- For Withdraw: data contains (assets, shares) - first 32 bytes is assets
        coalesce(pc_dbt_db.prod.hex_to_int(substr(data, 3, 64))::numeric, 0) as assets_raw
    from {{ ref('fact_hyperevm_events') }}
    where lower(contract_address) in (select vault_address from felix_vault_addresses)
      and topic_zero in (
          '0xdcbc1c05240f31ff3ad067ef1ee35ce4997762752e3a095284754544f4c709d7', -- Deposit
          '0xfbde797d201c681b91056529119e0b02407c7bb96a4a2c75c01fc9667232c8db'  -- Withdraw
      )
),

classified_events as (
    select
        event_date,
        vault_address,
        case
            when topic_zero = '0xdcbc1c05240f31ff3ad067ef1ee35ce4997762752e3a095284754544f4c709d7' then 'deposit'
            when topic_zero = '0xfbde797d201c681b91056529119e0b02407c7bb96a4a2c75c01fc9667232c8db' then 'withdraw'
        end as flow_type,
        assets_raw
    from raw_events
),

-- Aggregate daily flows per vault
daily_flows as (
    select
        event_date,
        vault_address,
        sum(case when flow_type = 'deposit' then assets_raw else 0 end) as deposits_raw,
        sum(case when flow_type = 'withdraw' then assets_raw else 0 end) as withdrawals_raw,
        sum(case when flow_type = 'deposit' then assets_raw else -assets_raw end) as net_flow_raw
    from classified_events
    group by 1, 2
),

-- Calculate running TVL per vault
running_tvl as (
    select
        event_date,
        vault_address,
        deposits_raw,
        withdrawals_raw,
        net_flow_raw,
        sum(net_flow_raw) over (
            partition by vault_address
            order by event_date
            rows between unbounded preceding and current row
        ) as tvl_raw
    from daily_flows
),

-- Get the latest TVL per vault per day using date spine
date_spine as (
    select date
    from {{ ref('dim_date_spine') }}
    where date >= '2024-01-01'
      and date < to_date(sysdate())
),

vault_dates as (
    select
        d.date,
        v.vault_address
    from date_spine d
    cross join felix_vault_addresses v
),

-- Forward fill TVL for each vault
filled_tvl as (
    select
        vd.date,
        vd.vault_address,
        last_value(rt.tvl_raw ignore nulls) over (
            partition by vd.vault_address
            order by vd.date
            rows between unbounded preceding and current row
        ) as tvl_raw
    from vault_dates vd
    left join running_tvl rt
        on vd.date = rt.event_date
        and vd.vault_address = rt.vault_address
),

-- Aggregate across all vaults and convert to USD (stablecoin vaults, 6 decimals for USDC)
daily_tvl as (
    select
        date,
        sum(coalesce(tvl_raw, 0)) / 1e17 as tvl
    from filled_tvl
    group by 1
)

select
    date,
    tvl,
    'hyperevm' as chain
from daily_tvl
where tvl > 0
order by date desc
