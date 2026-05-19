-- Test: chain_assignment CTE returns exactly 1 row per registered (chain, vm_type)
--
-- Every Bronze model does:
--   cross join chain_assignment c
-- where chain_assignment filters gold_chains_metadata by chain + vm_type + is_current.
--
-- If gold_chains_metadata has 0 or 2+ current rows for any (chain, vm_type),
-- the cross join would drop all rows (0) or duplicate them (2+).
-- This test ensures exactly 1 current row per registered (chain, vm_type) pair
-- across all VM families: EVM, SVM, NEARVM, TVM, MoveVM, Cosmos, XRPL.

{% set all_registered_pairs = [] %}
{% set vm_families = [
    {'family': 'evm',    'chains': evm_chains_config(),    'vm_type': 'evm'},
    {'family': 'svm',    'chains': svm_chains_config(),    'vm_type': 'svm'},
    {'family': 'nearvm', 'chains': nearvm_chains_config(), 'vm_type': 'nearvm'},
    {'family': 'tvm',    'chains': tvm_chains_config(),    'vm_type': 'tvm'},
    {'family': 'movevm', 'chains': movevm_chains_config(), 'vm_type': 'movevm'},
    {'family': 'cosmos', 'chains': cosmos_chains_config(), 'vm_type': 'cosmos'},
    {'family': 'xrpl',   'chains': xrpl_chains_config(),   'vm_type': 'xrpl'},
] %}
{% for vm_fam in vm_families %}
    {% for chain_config in vm_fam.chains %}
        {% do all_registered_pairs.append({
            'chain': chain_config.name,
            'vm_type': vm_fam.vm_type,
            'family': vm_fam.family
        }) %}
    {% endfor %}
{% endfor %}

{% if all_registered_pairs | length > 0 %}
with chain_counts as (
    select
        chain,
        vm_type,
        count(*) as row_count
    from {{ ref('gold_chains_metadata') }}
    where is_current = true
    group by chain, vm_type
),

registered_pairs as (
    select
        column1::varchar as chain,
        column2::varchar as vm_type,
        column3::varchar as config_family
    from values
    {% for pair in all_registered_pairs %}
        ('{{ pair.chain }}', '{{ pair.vm_type }}', '{{ pair.family }}'){% if not loop.last %},{% endif %}
    {% endfor %}
),

-- Check 1: registered pairs with != 1 current row (fan-out or silent-drop risk)
bad_counts as (
    select
        cc.chain,
        cc.vm_type,
        rp.config_family,
        cc.row_count,
        'Expected exactly 1 current row, got ' || cc.row_count::varchar as failure_reason
    from chain_counts cc
    inner join registered_pairs rp
        on cc.chain = rp.chain and cc.vm_type = rp.vm_type
    where cc.row_count != 1
),

-- Check 2: registered pairs absent from gold_chains_metadata entirely
missing_pairs as (
    select
        rp.chain,
        rp.vm_type,
        rp.config_family,
        0 as row_count,
        'Registered in ' || rp.config_family || '_chains_config but absent from gold_chains_metadata' as failure_reason
    from registered_pairs rp
    left join chain_counts cc
        on cc.chain = rp.chain and cc.vm_type = rp.vm_type
    where cc.chain is null
)

-- Test passes if no rows returned (all registered pairs have exactly 1 current row)
select chain, vm_type, config_family, row_count, failure_reason
from bad_counts
union all
select chain, vm_type, config_family, row_count, failure_reason
from missing_pairs

{% else %}
select
    null::varchar as chain,
    null::varchar as vm_type,
    null::varchar as config_family,
    null::number  as row_count,
    null::varchar as failure_reason
where false
{% endif %}
