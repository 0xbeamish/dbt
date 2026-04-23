{{ config(
    tags=['labeled_view_coverage'],
    severity='warn',
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Test: vw_evm_token_transfers_labeled — label-resolution buckets populated
--
-- Phase 1.8 of metrics-mart v1: the labeled view feeds Phase 1.1+ cubes (unique_senders
-- fresh recompute, grain-gap cubes). A silent short-circuit in the LEFT JOIN chain
-- against dim_all_addresses_labeled_gold / eoa_addresses would quietly zero a bucket
-- (e.g., every EOA suddenly appearing unlabeled, or the label join failing only for
-- contract addresses) and produce wrong DAU numbers with no test failure. This test
-- counts five label-resolution buckets per (chain, direction) and returns rows where
-- any bucket silently drops.
--
-- Two independent enrichment sources are audited:
--
--   label dim         — dim_all_addresses_labeled_gold, surfaced on the view as
--                       from_application_id / to_application_id (the address label
--                       join this test is primarily auditing)
--   protocol_contracts — gold_protocol_contracts, surfaced on the view via tt.* from
--                       the enriched view as from_address_type / to_address_type
--                       (classification of known treasury/bridge/infrastructure
--                       contracts by parent protocol)
--
-- The five buckets per direction (from / to):
--
--   eoa_labeled           — is_wallet=TRUE  AND <dir>_application_id  IS NOT NULL
--                           (EOA with label-dim hit — e.g., known CEX hot wallet)
--   eoa_unlabeled         — is_wallet=TRUE  AND <dir>_application_id  IS NULL
--                           (EOA without label-dim hit — unknown wallet)
--   contract_labeled      — is_wallet=FALSE AND <dir>_application_id  IS NOT NULL
--                           (contract with label-dim hit — audits the label join
--                           across the contract address class; without this bucket a
--                           contract-only join break is invisible)
--   contract_classified   — is_wallet=FALSE AND <dir>_address_type    IS NOT NULL
--                           (contract with protocol_contracts hit — known
--                           treasury/bridge/infrastructure contract)
--   contract_unclassified — is_wallet=FALSE AND <dir>_address_type    IS NULL
--                           (contract without protocol_contracts hit)
--
-- Note eoa_labeled and contract_labeled both read <dir>_application_id — they split
-- the label-dim join by address class so a class-scoped short-circuit surfaces
-- instead of being masked by the other class. Similarly contract_classified and
-- contract_unclassified both read <dir>_address_type and audit the independent
-- protocol_contracts join surfaced through the enriched view.
--
-- Severity: warn initially. Per plan §1.8, promote to error after a 14-day
-- steady-state window confirms stable coverage across all active chains. Before
-- promotion, the existence-only floor (bucket > 0) should be replaced with a
-- rate-based threshold — tracked as a follow-up issue (see PR #3929 body).
--
-- Lookback window is parameterized via --vars; default 7 days (excluding today to
-- avoid partial-day noise).
--
-- Chains with transfer volume below `labeled_view_coverage_min_rows` in the window
-- are excluded to avoid false positives on tiny/newly-enabled chains that may
-- legitimately have zero rows in one bucket.

{% set lookback_days = var('labeled_view_coverage_lookback_days', 7) %}
{% set min_rows = var('labeled_view_coverage_min_rows', 1000) %}

with transfers as (
    select
        chain,
        is_from_wallet,
        is_to_wallet,
        from_application_id,
        to_application_id,
        from_address_type,
        to_address_type
    from {{ ref('vw_evm_token_transfers_labeled') }}
    where block_date >= current_date - {{ lookback_days }}
        and block_date < current_date
),

from_classes as (
    select
        chain,
        'from' as direction,
        count(*) as total_rows,
        count_if(is_from_wallet and from_application_id is not null) as eoa_labeled,
        count_if(is_from_wallet and from_application_id is null) as eoa_unlabeled,
        count_if(not is_from_wallet and from_application_id is not null) as contract_labeled,
        count_if(not is_from_wallet and from_address_type is not null) as contract_classified,
        count_if(not is_from_wallet and from_address_type is null) as contract_unclassified
    from transfers
    group by chain
),

to_classes as (
    select
        chain,
        'to' as direction,
        count(*) as total_rows,
        count_if(is_to_wallet and to_application_id is not null) as eoa_labeled,
        count_if(is_to_wallet and to_application_id is null) as eoa_unlabeled,
        count_if(not is_to_wallet and to_application_id is not null) as contract_labeled,
        count_if(not is_to_wallet and to_address_type is not null) as contract_classified,
        count_if(not is_to_wallet and to_address_type is null) as contract_unclassified
    from transfers
    group by chain
),

combined as (
    select * from from_classes
    union all
    select * from to_classes
)

select
    chain,
    direction,
    total_rows,
    eoa_labeled,
    eoa_unlabeled,
    contract_labeled,
    contract_classified,
    contract_unclassified
from combined
where total_rows >= {{ min_rows }}
    and (
        eoa_labeled = 0
        or eoa_unlabeled = 0
        or contract_labeled = 0
        or contract_classified = 0
        or contract_unclassified = 0
    )
