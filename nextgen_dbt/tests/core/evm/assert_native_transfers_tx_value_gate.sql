-- Test: native_transfer_source = 'tx_value' ONLY fires for chains NOT in evm_chains_config()'s
-- trace-enabled list.
--
-- The capability gate in fact_evm_native_transfers.sql routes each chain to exactly one primary
-- source: traces for trace-enabled chains, tx.value for the rest. A tx_value row for a
-- trace-enabled chain means the gate regressed — expect 2× overcount (tx_value and trace rows
-- for the same transfer).
--
-- The expected trace-enabled chain list is rendered from evm_chains_config() at parse time —
-- same source of truth the gate itself reads.
--
-- Scoped to the 3-day lookback window to stay cheap in CI.

{%- set trace_enabled_chain_names = [] -%}
{%- for c in evm_chains_config() -%}
    {%- if 'traces' in c.enabled_facts -%}
        {%- do trace_enabled_chain_names.append(c.name) -%}
    {%- endif -%}
{%- endfor -%}

{%- if trace_enabled_chain_names | length == 0 -%}
-- No trace-enabled chains in config; nothing can regress. Return zero rows.
select 1 as bad_row_count where false
{%- else -%}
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
{%- endif -%}
