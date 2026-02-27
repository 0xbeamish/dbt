{{ config(
    materialized="incremental",
    unique_key=["date", "chain_name", "asset_id"],
    snowflake_warehouse="STANDARD_8D737A18"
) }}


{% set premint_chains = ['aptos', 'avalanche', 'celo', 'ethereum', 'kaia', 'polygon', 'solana', 'sui', 'ton', 'tron', 'katana', 'near'] %}
{% set bridge_chains = ['ethereum', 'tron', 'arbitrum'] %}
{% set zeroed_bridge_chains = ['ethereum', 'tron'] %}
{% set premint_only_chains = ['aptos', 'avalanche', 'celo', 'kaia', 'polygon', 'solana', 'sui', 'ton', 'katana', 'near'] %}

with
    bridge_addresses as (
        {% for chain in bridge_chains %}
            select
                '{{ chain }}' as chain
                , contract_address
                , premint_address
                , 'bridge_address' as type
            from {{ ref("fact_" ~ chain ~ "_stablecoin_bridge_addresses") }}
            {% if not loop.last %} union all {% endif %}
        {% endfor %}
    )
    , premint_addresses as (
        {% for chain in premint_chains %}
            select
                '{{ chain }}' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from {{ ref("fact_" ~ chain ~ "_stablecoin_premint_addresses") }}
            {% if not loop.last %} union all {% endif %}
        {% endfor %}
    )
    -- Addresses whose stablecoin_supply is zeroed (or row removed) by the labels macro.
    -- The labels macro zeroes bridge+premint on ETH/TRN, premint-only on 10 other chains.
    -- When supply=0 AND no transfers, the row is removed entirely from the labels table.
    , zeroed_address_list as (
        {% for chain in zeroed_bridge_chains %}
            select '{{ chain }}' as chain, lower(premint_address) as address
            from {{ ref("fact_" ~ chain ~ "_stablecoin_bridge_addresses") }}
            union all
            select '{{ chain }}' as chain, lower(premint_address) as address
            from {{ ref("fact_" ~ chain ~ "_stablecoin_premint_addresses") }}
            union all
        {% endfor %}
        {% for chain in premint_only_chains %}
            select '{{ chain }}' as chain, lower(premint_address) as address
            from {{ ref("fact_" ~ chain ~ "_stablecoin_premint_addresses") }}
            {% if not loop.last %} union all {% endif %}
        {% endfor %}
    )
    -- Raw balances for the ~58 zeroed addresses, sourced directly from per-chain fact tables.
    -- PR #2972 repointed this model to a source that zeroes/removes bridge+premint supply.
    -- This CTE restores the true balances for those addresses.
    -- 7-day lookback: matches the Iceberg sync window (DELETE+INSERT last 7 days)
    -- so silver, gold, and Iceberg all reprocess the same date range.
    , raw_special_balances as (
        {% for chain in zeroed_bridge_chains %}
            select
                date
                , '{{ chain }}' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from {{ ref("fact_" ~ chain ~ "_stablecoin_balances") }}
            where lower(address) in (
                select lower(premint_address) from {{ ref("fact_" ~ chain ~ "_stablecoin_bridge_addresses") }}
                union all
                select lower(premint_address) from {{ ref("fact_" ~ chain ~ "_stablecoin_premint_addresses") }}
            )
            {% if is_incremental() %}
                and date >= (select DATEADD('day', -7, max(date)) from {{ this }})
            {% endif %}
            union all
        {% endfor %}
        {% for chain in premint_only_chains %}
            select
                date
                , '{{ chain }}' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from {{ ref("fact_" ~ chain ~ "_stablecoin_balances") }}
            where lower(address) in (
                select lower(premint_address) from {{ ref("fact_" ~ chain ~ "_stablecoin_premint_addresses") }}
            )
            {% if is_incremental() %}
                and date >= (select DATEADD('day', -7, max(date)) from {{ this }})
            {% endif %}
            {% if not loop.last %} union all {% endif %}
        {% endfor %}
    )
    -- Combined source: labels for normal addresses, raw for special addresses.
    -- This avoids both the zeroing issue AND the row-removal issue in the labels pipeline.
    , combined_source as (
        select lbl.date, lbl.chain, lbl.address, lbl.contract_address, lbl.symbol, lbl.stablecoin_supply
        from {{ ref("agg_daily_stablecoin_breakdown_with_labels") }} lbl
        where not exists (
            select 1 from zeroed_address_list z
            where z.chain = lbl.chain
                and z.address = lower(lbl.address)
        )
        {% if is_incremental() %}
            and lbl.date >= (select DATEADD('day', -7, max(date)) from {{ this }})
        {% endif %}

        union all

        select date, chain, address, contract_address, symbol, stablecoin_supply
        from raw_special_balances
    )

select
    date
    , t1.chain as chain_name
    , ca.chain_agnostic_id as chain_id
    , case
        when substr(ca.chain_agnostic_id, 0, 7) = 'eip155:' then lower(ca.chain_agnostic_id || ':' || replace(replace(t1.contract_address, '0x', ''), '0:', ''))
        when substr(ca.chain_agnostic_id, 0, 11) = 'sui:mainnet' then ca.chain_agnostic_id || ':' || SPLIT_PART(replace(t1.contract_address, '0x', ''), '::', 1)
        else ca.chain_agnostic_id || ':' || replace(replace(t1.contract_address, '0x', ''), '0:', '')
    end as asset_id
    , t1.contract_address
    , case
        when t1.symbol = 'USDFALCON' then 'USDF'
        when t1.symbol = 'S_USD' then 'SUSD'
        else t1.symbol
    end as asset_symbol
    , sum(
        case
            when t2.type is null then stablecoin_supply
            else 0
        end
    ) as native_usd
    , sum(
        case
            when pa.type = 'premint_address' then stablecoin_supply
            else 0
        end
    ) as not_issued_usd
    , sum(
        case
            when t2.type = 'bridged' then stablecoin_supply
            when ba.type = 'bridge_address' then -1 * stablecoin_supply
            else 0
        end
    ) as bridged_usd
    , native_usd - not_issued_usd + bridged_usd as net_circulation_usd
from combined_source t1
-- Used to maintain the bridge metadata for each stablecoin. It is important to update
-- this table when adding new stablecoins.
left join {{ ref("stablecoin_contract_bridged_metadata") }} t2
    on lower(t1.contract_address) = lower(t2.contract_address)
    and t1.chain = t2.chain
left join {{ ref("chain_agnostic_ids") }} ca
    on t1.chain = ca.chain
left join bridge_addresses ba
    on t1.chain = ba.chain
    and lower(t1.address) = lower(ba.premint_address)
left join premint_addresses pa
    on t1.chain = pa.chain
    and lower(t1.address) = lower(pa.premint_address)
    and lower(t1.contract_address) = lower(pa.contract_address)
group by 1, 2, 3, 4, 5, 6
union all
--hypercore bridge
-- A large amount of USDC is bridged to Hypercore but we dont track the data in agg_daily_stablecoin_balances
-- so we need to add it manually by tracking the amount in the bridge address.
select
    date
    , 'hypercore' as chain_name
    , 'hypercore:mainnet' as chain_id
    , 'hypercore:mainnet:0xaf88d065e77c8cc2239327c5edb3a432268e5831' as asset_id
    , '0xaf88d065e77c8cc2239327c5edb3a432268e5831' as contract_address
    , 'USDC' as asset_symbol
    , 0 as native_usd
    , 0 as not_issued_usd
    , stablecoin_supply as bridged_usd
    , stablecoin_supply as net_circulation_usd
from {{ ref('agg_daily_stablecoin_breakdown_with_labels')}} t1
where lower(t1.contract_address) = lower('0xaf88d065e77c8cc2239327c5edb3a432268e5831')
    and t1.chain = 'arbitrum'
    and lower(t1.address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7')
    {% if is_incremental() %}
        and date >= (select DATEADD('day', -7, max(date)) from {{ this }})
    {% endif %}

-- native_usd: the amount issued natively on-chain or zero for bridged chains
-- not_issued_usd: the amount held in treasuries
-- bridged_usd: the amount bridged, so negative for native chains and positive for bridged chains
-- net_circulation_usd: native_usd - not_issued_usd + bridged_usd
