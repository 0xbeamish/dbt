{% macro validate_chain_names(chain_list, var_name) %}
{#-
    Validate every element of chain_list against the canonical chain enum
    from all_chains_config() (parse-time, composes 7 per-VM configs).
    Fails loud on unknown names with the full canonical set in the error
    message.

    Why this exists: even with require_string_list ensuring a list, an operator
    can still pass a typo'd chain name (`['eth']` instead of `['ethereum']`).
    The downstream macros would emit valid-shape SQL that matches zero rows in
    the chain dim — same silent no-op outcome via a different vector. Enum
    validation closes that gap.

    No "did you mean?" hints — KISS. The canonical chain set (36 canonical names) is
    short enough that dumping the full list in the error message lets the
    operator self-correct without algorithmic suggestion logic.

    Empty list is the "all chains" sentinel — return immediately.

    Args:
      chain_list: list[str] — already shape-validated by require_string_list.
      var_name: str — for error message.

    Returns:
      chain_list (pass-through on success); raises compiler_error otherwise.

    Usage immediately after require_string_list:
      {% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
      {% do validate_chain_names(only_run_chains, 'only_run_chains') %}
-#}
{%- if chain_list | length == 0 -%}
    {%- do return(chain_list) -%}
{%- endif -%}

{%- set canonical = all_chains_config() -%}
{%- set unknown = [] -%}
{%- for name in chain_list -%}
    {%- if (name | lower) not in canonical -%}
        {%- do unknown.append(name) -%}
    {%- endif -%}
{%- endfor -%}

{%- if unknown | length > 0 -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " contains unknown chain name(s): " ~ (unknown | join(", "))
        ~ ". Canonical names: " ~ (canonical | join(", "))
        ~ ". Source: nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv (chain column)."
    ) -%}
{%- endif -%}

{%- do return(chain_list) -%}
{% endmacro %}
