{% set lookback_days = get_lookback_days() %}
{% set only_run_chains_var = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains_var, 'only_run_chains') %}
{% set fully_backfill_chains_var = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains_var, 'fully_backfill_chains') %}
{% set factory_deploy_threshold = var('factory_deploy_threshold', 10) %}

{{ config(
    materialized="incremental",
    unique_key=["address", "chain", "domain", "evidence_label"],
    incremental_strategy="merge",
    merge_exclude_columns=["discovered_at", "ingested_at", "metadata"],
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
    Deployment Info Discovery — evidence from trace data.

    Detects:
      - Deployed contracts: deployer, deployment date, creation type (CREATE/CREATE2)
      - Factories: addresses that deploy >= factory_deploy_threshold contracts
      - DELEGATECALL initiators: addresses that initiate successful DELEGATECALL
        (proxies, diamonds, multisig modules — not just upgradeability patterns)
      - Self-destructed: addresses that execute successful SELFDESTRUCT

    Single scan of FACT_TRACES filtered to type IN ('CREATE', 'CREATE2',
    'DELEGATECALL', 'SELFDESTRUCT') — <2% of all traces.

    NULL on chains without trace data (currently ETH + Linea, expanding).

    Known limitations:
      - Factory detection uses from_address which includes EOAs. A developer
        deploying >= threshold contracts (e.g., token + proxy + impl) gets
        labeled as a factory. Foxxed resolves false positives at review time.
      - SELFDESTRUCT semantics changed with EIP-6780 (Ethereum Dencun, March
        2024): post-Dencun, SELFDESTRUCT only deletes storage/code if the
        contract was deployed in the same transaction. Consumers should not
        treat self_destructed as "contract is dead" for post-Dencun blocks.
      - metadata is protected by merge_exclude_columns — on incremental runs
        it retains the first-seen value, not cumulative. The primary signal
        is the evidence label itself; metadata is supplementary.

    Incremental: uses build_chain_date_cte_filter / build_chain_date_pred_filter
    macros with incremental predicates for target-side partition pruning.

    Output: standard evidence schema (address, chain, domain, evidence_label,
    source, discovered_at, metadata).
#}

with

-- =========================================================================
-- Single scan of traces for all enrichment signals
-- =========================================================================
trace_base as (
    SELECT
        lower(from_address) as from_addr,
        lower(to_address) as to_addr,
        chain,
        type,
        trace_succeeded,
        block_timestamp
    FROM {{ ref('fact_evm_traces') }} t
    WHERE t.type IN ('CREATE', 'CREATE2', 'DELEGATECALL', 'SELFDESTRUCT')
        AND {{ build_chain_date_cte_filter(lookback_days, fully_backfill_chains_var, 't') }}
),

-- =========================================================================
-- Deployment metadata
-- =========================================================================
deployment_evidence as (
    SELECT
        to_addr as address,
        chain,
        MIN(block_timestamp) as discovered_at,
        OBJECT_CONSTRUCT(
            'deployer_address', MIN_BY(from_addr, block_timestamp),
            'deployment_date', MIN(block_timestamp),
            'creation_type', MIN_BY(type, block_timestamp),
            'is_create2', MAX(CASE WHEN type = 'CREATE2' THEN TRUE ELSE FALSE END)
        ) as metadata
    FROM trace_base
    WHERE type IN ('CREATE', 'CREATE2')
        AND to_addr IS NOT NULL
        AND trace_succeeded = true
    GROUP BY 1, 2
),

-- =========================================================================
-- Factory detection (deploys >= factory_deploy_threshold contracts, default 10)
-- =========================================================================
factory_evidence as (
    SELECT
        from_addr as address,
        chain,
        MIN(block_timestamp) as discovered_at,
        OBJECT_CONSTRUCT(
            'contracts_deployed_at_discovery', COUNT(DISTINCT to_addr)
        ) as metadata
    FROM trace_base
    WHERE type IN ('CREATE', 'CREATE2')
        AND to_addr IS NOT NULL
        AND trace_succeeded = true
    GROUP BY 1, 2
    HAVING COUNT(DISTINCT to_addr) >= {{ factory_deploy_threshold }}
),

-- =========================================================================
-- DELEGATECALL detection (from_address initiates DELEGATECALL)
-- In a DELEGATECALL, from_address = caller (proxy/diamond/multisig),
-- to_address = implementation. We label from_addr.
-- Named "delegatecall_initiator" not "proxy" because DELEGATECALL is used
-- by diamonds (EIP-2535), multisig modules, libraries — not just proxies.
-- =========================================================================
delegatecall_evidence as (
    SELECT
        from_addr as address,
        chain,
        MIN(block_timestamp) as discovered_at
    FROM trace_base
    WHERE type = 'DELEGATECALL'
        AND from_addr IS NOT NULL
        AND trace_succeeded = true
    GROUP BY 1, 2
),

-- =========================================================================
-- Self-destruct detection
-- =========================================================================
selfdestruct_evidence as (
    SELECT
        from_addr as address,
        chain,
        MIN(block_timestamp) as discovered_at
    FROM trace_base
    WHERE type = 'SELFDESTRUCT'
        AND trace_succeeded = true
    GROUP BY 1, 2
),

-- =========================================================================
-- Combine into standard evidence schema
-- =========================================================================
all_evidence as (
    SELECT
        address,
        chain,
        'deployment' as domain,
        'deployed' as evidence_label,
        'deployment_discovery' as source,
        discovered_at,
        metadata
    FROM deployment_evidence

    UNION ALL

    SELECT
        address,
        chain,
        'contract_type' as domain,
        'factory' as evidence_label,
        'deployment_discovery' as source,
        discovered_at,
        metadata
    FROM factory_evidence

    UNION ALL

    SELECT
        address,
        chain,
        'contract_type' as domain,
        'delegatecall_initiator' as evidence_label,
        'deployment_discovery' as source,
        discovered_at,
        NULL::variant as metadata
    FROM delegatecall_evidence

    UNION ALL

    SELECT
        address,
        chain,
        'contract_type' as domain,
        'self_destructed' as evidence_label,
        'deployment_discovery' as source,
        discovered_at,
        NULL::variant as metadata
    FROM selfdestruct_evidence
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
