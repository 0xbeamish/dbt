{#
    chain_assignment
    ================
    Emits the canonical `chain_assignment` CTE that bronze chain models use to
    pin per-chain dimension columns (artemis_chain_id, chain, vm_type) onto
    each raw row via CROSS JOIN at the end of the bronze SELECT.

    Why the macro exists (Chris ratify msg 2896 / 2901):
    `gold_chains_metadata` is SCD2 keyed by (chain, vm_type) — so multi-VM
    chains (Tron → tvm + evm; Sei → cosmos + evm) hold TWO is_current=TRUE
    rows, one per VM context. Bronze CTEs that filtered on
    `chain = X AND is_current = true` without a `vm_type` filter therefore
    returned N=2 rows for those chains, and the downstream CROSS JOIN produced
    a 2× byte-identical row fan-out — the 2026-05-07 → 2026-05-11 Tron + Sei
    bronze duplicate incident. Consolidating the pattern into a macro with a
    required `vm_type` parameter forces every caller to declare its VM
    context at the call site, so future multi-VM chain rollouts cannot
    silently fan out.

    Both arguments are REQUIRED — no defaults. Folder convention drives the
    value passed by each caller:

        chains/evm/<chain>/*       → vm_type='evm'
        chains/svm/<chain>/*       → vm_type='svm'
        chains/movevm/<chain>/*    → vm_type='movevm'
        chains/nearvm/<chain>/*    → vm_type='nearvm'
        chains/tvm/<chain>/*       → vm_type='tvm'   (TON — note: Tron is
                                                       under chains/evm/)
        chains/xrpl/<chain>/*      → vm_type='xrpl'
        chains/cosmos/<chain>/*    → vm_type='cosmos'
        chains/hypercore/<chain>/* → vm_type='hypercore'

    The (chain, vm_type, is_current=TRUE) tuple is unique by the dim's SCD2
    invariant — so the CTE always returns exactly 1 row, and the downstream
    CROSS JOIN is a no-fan-out scalar augmentation.

    Args:
        chain_name: Chain slug (e.g. 'tron', 'sei', 'ethereum'). Matches the
                    `chain` column in `gold_chains_metadata`.
        vm_type:    VM context (e.g. 'evm', 'svm'). Matches the `vm_type`
                    column. Pin to the directory's VM so multi-VM chains
                    don't fan out at CROSS JOIN time.

    Output: a CTE block named `chain_assignment` with columns
            (artemis_chain_id, chain, vm_type), suitable for inclusion in a
            `with ... as (...), ...` chain.

    Usage:

        with raw_X as (
            select * from {{ ref('raw_X') }}
            where {{ build_date_cte_filter(...) }}
        ),

        {{ chain_assignment('tron', 'evm') }}

        select ...
        from raw_X rx
        cross join chain_assignment c
#}

{% macro chain_assignment(chain_name, vm_type) %}
chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref('gold_chains_metadata') }}
    where chain = '{{ chain_name }}'
      and is_current = true
      and vm_type = '{{ vm_type }}'
)
{% endmacro %}
