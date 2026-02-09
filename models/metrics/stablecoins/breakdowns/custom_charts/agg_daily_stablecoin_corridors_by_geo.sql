{{
    config(
        materialized="incremental",
        snowflake_warehouse="STABLECOIN_V2_LG",
        unique_key=[
            "date_granularity",
            "chain",
            "symbol",
            "sender_country",
            "receiver_country"
        ]
    )
}}

/*
Stablecoin Cross-Border Corridor Analysis

This model aggregates stablecoin transfers by sender/receiver country
pairs (corridors), enabling analysis of:
- Top cross-border payment corridors
- Domestic vs cross-border volume split
- Geographic flow patterns

Methodology:
- Joins transfers to dim_geo_labels to get sender/receiver countries
- Excludes known CEX, bridge, infrastructure, and DeFi protocol addresses
- Excludes self-transfers (from_address = to_address)
- Requires minimum $1 transfer volume to filter dust

Exclusions (104M+ addresses):
- CEX: Centralized exchanges (cefi, cex)
- Bridges: Cross-chain bridges
- Infrastructure: Wallets, name services, privacy tools
- Market Makers: Institutional liquidity providers
- DeFi: AMMs, DEXs, lending protocols, aggregators
- Stablecoin Contracts: Issuer/mint addresses

Confidence: Medium - depends on geo label coverage
*/

{% set chains = ['ethereum', 'solana', 'tron', 'base', 'celo'] %}

with excluded_addresses as (
    -- Addresses to exclude (CEX, bridges, infrastructure, DeFi protocols)
    select distinct
        address
        , chain
    from {{ ref('dim_all_addresses_labeled_gold') }}
    where
        -- CEX, bridges, infrastructure
        artemis_category_id in ('cefi', 'bridge', 'infrastructure')
        -- DeFi protocols (AMMs, DEXs, lending, etc.)
        or artemis_category_id = 'defi'
        -- Stablecoin issuer/contract addresses
        or artemis_category_id = 'stablecoin'
        -- Specific subcategories
        or artemis_sub_category_id in (
            'cex', 'bridge', 'market_maker',
            'amm', 'dex', 'aggregator', 'spot'
        )
)

, transfers as (
    {% for chain in chains %}
    select
        date_trunc('day', block_timestamp) as date_granularity
        , '{{ chain }}' as chain
        , symbol
        , lower(from_address::varchar) as from_address
        , lower(to_address::varchar) as to_address
        , transfer_volume
    from {{ ref('fact_' ~ chain ~ '_stablecoin_transfers') }}
    where
        from_address::varchar <> to_address::varchar
        and transfer_volume >= 1.0
        and date_granularity >= '2024-01-01'
    {% if is_incremental() %}
        and date_granularity >= (
            select dateadd('day', -3, max(date_granularity))
            from {{ this }}
        )
    {% endif %}
    {% if not loop.last %}union all{% endif %}
    {% endfor %}
)

, geo_enriched as (
    select
        t.date_granularity
        , t.chain
        , t.symbol
        , t.from_address
        , t.to_address
        , t.transfer_volume
        , g1.country as sender_country
        , g1.subregion as sender_subregion
        , g2.country as receiver_country
        , g2.subregion as receiver_subregion
    from transfers as t
    left join pc_dbt_db.prod.dim_geo_labels as g1
        on t.from_address = lower(g1.address)
        and t.chain = g1.chain
    left join pc_dbt_db.prod.dim_geo_labels as g2
        on t.to_address = lower(g2.address)
        and t.chain = g2.chain
    where
        not exists (
            select 1
            from excluded_addresses as e
            where lower(e.address) = t.from_address and e.chain = t.chain
        )
        and not exists (
            select 1
            from excluded_addresses as e
            where lower(e.address) = t.to_address and e.chain = t.chain
        )
)

select
    date_granularity
    , chain
    , symbol
    , sender_country
    , receiver_country
    , coalesce(sender_country, 'unknown')
        || ' -> '
        || coalesce(receiver_country, 'unknown') as corridor
    , case
        when sender_country is null or receiver_country is null
            then 'unlabeled'
        when sender_country = receiver_country then 'domestic'
        else 'cross_border'
    end as transfer_type
    , sum(transfer_volume) as volume_usd
    , count(*) as tx_count
    , count(distinct from_address) as unique_senders
    , count(distinct to_address) as unique_receivers
from geo_enriched
group by 1, 2, 3, 4, 5, 6, 7
