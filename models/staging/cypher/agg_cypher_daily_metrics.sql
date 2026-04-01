-- Daily aggregated metrics for Cypher card at the (date, chain, token) grain.
-- Metrics: dau (distinct from_address), txns, transfer_volume.
-- DAU excludes Cypher's own settlement wallets to avoid counting internal movements as user activity.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="CYPHER",
        incremental_strategy="merge",
        unique_key=["date", "chain", "token"],
    )
}}

select
    date,
    chain,
    token,
    count(distinct case
        when lower(from_address) not in (
            -- Cypher EVM settlement wallets
            '0xcfdab76b36b33da54c08314a9f265588b67170dc',
            '0xcccd218a58b53c67fc17d8c87cb90d83614e35fd',
            '0x3cb7367ac1e6a439da1f1717f8055f02e3c9d56e',
            '0x154e719d0513b015194b8c6977e524508bb35276',
            '0x3fe1f351d4ba5f2e641325cdf73799868c13a085',
            -- Cypher Solana settlement wallet
            'gqo7nhmqm3wj1tmz3mtnv6jrzgkjjkd5jjbuvdqi6vmu',
            -- Cypher Tron settlement wallet
            'tfnzftx2qdtudc5nyhqytjngvsr8njbtku'
        ) then from_address
    end) as dau,
    count(*) as txns,
    sum(transfer_volume) as transfer_volume
from {{ ref("fact_cypher_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, chain, token
