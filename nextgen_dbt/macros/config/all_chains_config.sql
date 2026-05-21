{% macro all_chains_config() %}
{#-
    Returns a flat, de-duplicated, sorted list of canonical chain names across
    all VMs. Parse-time available (composes only parse-time macros — no
    run_query). Used by validate_chain_names to enable uniform compile-time
    fail-loud validation across all VM families.

    Source of truth: the 7 per-VM config macros (evm_chains_config,
    svm_chains_config, movevm_chains_config, nearvm_chains_config,
    tvm_chains_config, cosmos_chains_config, xrpl_chains_config), which are
    kept in sync with chains_seed.csv via the standard chain-onboarding flow.

    Why not query dim_chains_metadata: run_query requires execute context, so
    validation at parse time (config blocks, on-run-start hooks) would silently
    skip. Composing per-VM configs gives the same canonical set at parse time.
-#}
    {%- set names = [] -%}
    {%- for c in evm_chains_config() -%}{%- do names.append(c.name | lower) -%}{%- endfor -%}
    {%- for c in svm_chains_config() -%}{%- do names.append(c.name | lower) -%}{%- endfor -%}
    {%- for c in movevm_chains_config() -%}{%- do names.append(c.name | lower) -%}{%- endfor -%}
    {%- for c in nearvm_chains_config() -%}{%- do names.append(c.name | lower) -%}{%- endfor -%}
    {%- for c in tvm_chains_config() -%}{%- do names.append(c.name | lower) -%}{%- endfor -%}
    {%- for c in cosmos_chains_config() -%}{%- do names.append(c.name | lower) -%}{%- endfor -%}
    {%- for c in xrpl_chains_config() -%}{%- do names.append(c.name | lower) -%}{%- endfor -%}
    {{ return(names | unique | list | sort) }}
{% endmacro %}
