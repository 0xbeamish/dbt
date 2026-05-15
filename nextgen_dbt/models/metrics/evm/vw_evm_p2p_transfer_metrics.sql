{{ config(
    alias="evm_p2p_transfer_metrics",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics_evm",
    snowflake_warehouse='NEXTGEN_EVM_XS'
) }}

-- METRICS: Cross-chain daily P2P transfer metrics
--
-- Aggregates person-to-person (wallet-to-wallet) transfer volume and counts
-- from both native and token labeled views.
--
-- GRAIN: (block_date, artemis_chain_id)
--
-- Native transfers: Excludes gas fees (native_transfer_source != 'gas_fee')
--   because gas fees are protocol-level fees paid to validators, not P2P transfers.
--   Includes trace transfers (internal calls) and tx-value transfers (ETH sent via tx.value).
--
-- Token transfers: All token transfers classified as 'p2p' by the labeling macro.
--
-- DESIGN DECISION: Legacy double-counts stablecoins (native + token + stablecoin).
-- This view does NOT replicate that — stablecoins are a subset of token transfers,
-- so p2p_transfer_volume = native + token is the correct, non-overlapping formula.
--
-- DOWNSTREAM: Can be consumed by ez_<chain>_metrics for settlement_volume.

with p2p_native as (
    select
        block_date,
        chain,
        artemis_chain_id,
        sum(amount_usd) as p2p_native_transfer_volume,
        count(*) as p2p_native_transfer_count
    from {{ ref("vw_evm_native_transfers_labeled") }}
    where labeled_transfer_type = 'p2p'
      and native_transfer_source != 'gas_fee'
    group by 1, 2, 3
),

p2p_token as (
    select
        block_date,
        chain,
        artemis_chain_id,
        sum(amount_usd) as p2p_token_transfer_volume,
        count(*) as p2p_token_transfer_count
    from {{ ref("vw_evm_token_transfers_labeled") }}
    where labeled_transfer_type = 'p2p'
    group by 1, 2, 3
)

select
    coalesce(n.block_date, t.block_date) as block_date,
    coalesce(n.chain, t.chain) as chain,
    coalesce(n.artemis_chain_id, t.artemis_chain_id) as artemis_chain_id,
    coalesce(n.p2p_native_transfer_volume, 0) as p2p_native_transfer_volume,
    coalesce(t.p2p_token_transfer_volume, 0) as p2p_token_transfer_volume,
    coalesce(n.p2p_native_transfer_volume, 0)
        + coalesce(t.p2p_token_transfer_volume, 0) as p2p_transfer_volume,
    coalesce(n.p2p_native_transfer_count, 0) as p2p_native_transfer_count,
    coalesce(t.p2p_token_transfer_count, 0) as p2p_token_transfer_count,
    coalesce(n.p2p_native_transfer_count, 0)
        + coalesce(t.p2p_token_transfer_count, 0) as p2p_transfer_count
from p2p_native n
full outer join p2p_token t
    on n.block_date = t.block_date
    and n.artemis_chain_id = t.artemis_chain_id
