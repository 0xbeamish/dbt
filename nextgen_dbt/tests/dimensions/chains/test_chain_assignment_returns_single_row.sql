-- Test: chain_assignment CTE returns exactly 1 row per chain
--
-- Every Bronze model does:
--   cross join chain_assignment c
-- where chain_assignment filters gold_chains_metadata by chain + is_current.
--
-- If gold_chains_metadata has 0 or 2+ current rows for any chain,
-- the cross join would drop all rows (0) or duplicate them (2+).
-- This test ensures exactly 1 current row exists per registered EVM chain.

{% set evm_chains = evm_chains_config() %}

with chain_counts as (
    select
        chain,
        count(*) as row_count
    from {{ ref('gold_chains_metadata') }}
    where is_current = true
        and vm_type = 'evm'
    group by chain
),

-- Check 1: chains with != 1 current row
bad_counts as (
    select
        chain,
        row_count,
        'Expected exactly 1 current row, got ' || row_count::varchar as failure_reason
    from chain_counts
    where row_count != 1
),

-- Check 2: registered EVM chains missing from gold_chains_metadata entirely
{% set registered_chains = [] %}
{% for chain_config in evm_chains %}
    {% do registered_chains.append(chain_config.name) %}
{% endfor %}

{% if registered_chains | length > 0 %}
missing_chains as (
    select
        chain_name.value::varchar as chain,
        0 as row_count,
        'Registered in evm_chains_config but missing from gold_chains_metadata' as failure_reason
    from (
        select column1 as value from values
        {% for chain in registered_chains %}
            ('{{ chain }}'){% if not loop.last %},{% endif %}
        {% endfor %}
    ) as chain_name
    where chain_name.value::varchar not in (
        select chain from chain_counts
    )
)

-- Test passes if no rows returned (all chains have exactly 1 current row)
select * from bad_counts
union all
select * from missing_chains
{% else %}
missing_chains as (
    select null::varchar as chain, null::number as row_count, null::varchar as failure_reason
    where false
)

select * from bad_counts
union all
select * from missing_chains
{% endif %}
