-- Distinct user addresses that have interacted with Cypher wallets, derived from fact_cypher_transfers.
-- Excludes Cypher's own settlement wallets so retention analysis only tracks real users.
-- Used downstream by ez_cypher_monthly_retention for cohort analysis.
{{
    config(
        materialized="table",
        snowflake_warehouse="CYPHER"
    )
}}

select distinct
    from_address,
    date
from {{ ref("fact_cypher_transfers") }}
where lower(from_address) not in (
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
)
