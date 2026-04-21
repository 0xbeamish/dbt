{# Test: native_transfer_source = 'tx_value' ONLY fires for chains NOT in
   evm_chains_config()'s trace-enabled list. A tx_value row for a trace-enabled
   chain means the gate regressed — expect 2× overcount. The trace-enabled
   chain list is rendered at parse time from the same macro the gate reads.
   Scoped to a 3-day lookback to stay cheap in CI. #}

{% set trace_enabled_chain_names = [] %}
{% for c in evm_chains_config() %}
    {% if 'traces' in c.enabled_facts %}
        {% do trace_enabled_chain_names.append(c.name) %}
    {% endif %}
{% endfor %}

{% if trace_enabled_chain_names | length == 0 %}
select 1 as bad_row_count where false
{% else %}
select
    c.chain,
    nt.artemis_chain_id,
    nt.native_transfer_source,
    count(*) as bad_row_count
from {{ ref('fact_evm_native_transfers') }} nt
inner join {{ ref('gold_chains_metadata') }} c
    on nt.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
where nt.native_transfer_source = 'tx_value'
    and c.chain in (
        {% for n in trace_enabled_chain_names %}'{{ n }}'{% if not loop.last %}, {% endif %}{% endfor %}
    )
    and nt.block_date >= current_date - 3
    and nt.block_date < current_date
group by 1, 2, 3
{% endif %}
