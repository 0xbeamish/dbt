{% set lookback_days = get_lookback_days() %}
{% set only_run_chains_var = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains_var, 'only_run_chains') %}
{% set fully_backfill_chains_var = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains_var, 'fully_backfill_chains') %}
{# TODO: Replace hardcoded topic_0 with a lookup from gold_events_metadata once
   we can filter to ERC-20 specifically (requires indexed_topic_count from #3527).
   Filtering via events table today would require Transfer → token_transfer →
   ERC-20 chain which isn't cleaner than hardcoding. #}
{% set transfer_topic_0 = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef' %}

{{ config(
    materialized="incremental",
    unique_key=["address", "chain", "domain", "evidence_label"],
    incremental_strategy="merge",
    merge_exclude_columns=["discovered_at", "ingested_at"],
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, fully_backfill_chains_var, only_run_chains_var)
    ],
    post_hook=["{{ set_clustering_key(['chain', 'address']) }}"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    database="CORE",
    schema="DISCOVERY",
    group="core",
    enabled=false,
    tags=["discovery", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_discovery", false)
) }}

{#
    Address Type Discovery — evidence for address classification.

    Detects from on-chain data:
      - Contracts: addresses that appear as contract_address in events
                   OR as CREATE/CREATE2 targets in traces
      - Token contracts: contracts that emit Transfer events (topic_0 =
        0xddf252ad...). Note: this topic_0 is shared by ERC-20 and ERC-721
        — both get labeled token_contract. Refinement to erc20_token/erc721_token
        requires indexed_topic_count from the events dim (#3527).
      - Swap venues: contracts that emit Swap events

    EOA classification is NOT produced as explicit evidence. Foxxed derives
    EOA from the registry's seen_in_txs + absence of 'contract' evidence.
    This avoids the correctness hazard of premature EOA classification that
    could regress when contract evidence arrives later.

    Scans: This model independently scans fact_evm_events (also scanned by
    fact_evm_discovered_addresses for the address registry). This is an
    intentional trade-off — each model has a single concern and its own
    incremental lifecycle.

    Incremental: uses build_chain_date_cte_filter / build_chain_date_pred_filter
    macros with incremental predicates for target-side partition pruning.

    Output: standard evidence schema (address, chain, domain, evidence_label,
    source, discovered_at, metadata).
#}

with swap_topics as (
    SELECT DISTINCT topic_zero
    FROM {{ ref('gold_events_metadata') }}
    WHERE event_name = 'Swap'
        AND is_current = true
),

-- =========================================================================
-- EVENTS: single scan — detect contracts, tokens, swap venues
-- =========================================================================
event_evidence as (
    SELECT
        lower(e.contract_address) as address,
        e.chain,
        MIN(e.block_timestamp) as first_seen_at,
        MAX(CASE WHEN e.topic_0 = '{{ transfer_topic_0 }}' THEN TRUE ELSE FALSE END) as is_token,
        MAX(CASE WHEN e.topic_0 IN (SELECT topic_zero FROM swap_topics) THEN TRUE ELSE FALSE END) as is_swap_venue
    FROM {{ ref('fact_evm_events') }} e
    WHERE e.contract_address IS NOT NULL
        AND e.event_removed = false
        AND {{ build_chain_date_cte_filter(lookback_days, fully_backfill_chains_var, 'e') }}
    GROUP BY 1, 2
),

-- =========================================================================
-- TRACES: detect contracts via CREATE/CREATE2
-- =========================================================================
trace_evidence as (
    SELECT
        lower(t.to_address) as address,
        t.chain,
        MIN(t.block_timestamp) as first_seen_at
    FROM {{ ref('fact_evm_traces') }} t
    WHERE t.type IN ('CREATE', 'CREATE2')
        AND t.to_address IS NOT NULL
        AND t.trace_succeeded = true
        AND {{ build_chain_date_cte_filter(lookback_days, fully_backfill_chains_var, 't') }}
    GROUP BY 1, 2
),

-- =========================================================================
-- Combine and unpivot into evidence rows
-- =========================================================================
-- Both CTEs only contain contracts (event_evidence filters on contract_address,
-- trace_evidence filters on CREATE/CREATE2), so no WHERE needed.
contract_evidence as (
    SELECT address, chain, MIN(first_seen_at) as discovered_at
    FROM (
        SELECT address, chain, first_seen_at FROM event_evidence
        UNION ALL
        SELECT address, chain, first_seen_at FROM trace_evidence
    )
    GROUP BY 1, 2
),

token_evidence as (
    SELECT address, chain, first_seen_at as discovered_at
    FROM event_evidence
    WHERE is_token
),

swap_venue_evidence as (
    SELECT address, chain, first_seen_at as discovered_at
    FROM event_evidence
    WHERE is_swap_venue
),

all_evidence as (
    SELECT
        address,
        chain,
        'address_type' as domain,
        'contract' as evidence_label,
        'address_type_discovery' as source,
        discovered_at,
        NULL::variant as metadata
    FROM contract_evidence

    UNION ALL

    SELECT
        address,
        chain,
        'contract_type' as domain,
        'token_contract' as evidence_label,
        'address_type_discovery' as source,
        discovered_at,
        NULL::variant as metadata
    FROM token_evidence

    UNION ALL

    SELECT
        address,
        chain,
        'contract_type' as domain,
        'swap_venue' as evidence_label,
        'address_type_discovery' as source,
        discovered_at,
        NULL::variant as metadata
    FROM swap_venue_evidence
)

SELECT
    address,
    chain,
    domain,
    evidence_label,
    source,
    discovered_at,
    metadata,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
FROM all_evidence
