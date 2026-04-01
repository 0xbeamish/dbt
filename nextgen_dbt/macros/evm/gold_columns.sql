{#
    Generates a SELECT column list from the gold_schema config.

    Usage in Gold models:
        select
            {{ gold_columns('evm', 'transactions') }}
        from source

    Compiles to the full column list defined in gold_schema().
    Schema changes = edit gold_schema.sql, not 22+ per-chain Gold models.
#}

{% macro gold_columns(vm_type, fact_type) %}
  {%- set schema = gold_schema() -%}
  {%- set cols = schema.get(vm_type, {}).get(fact_type, []) -%}
  {%- if cols | length == 0 -%}
    {{ exceptions.raise_compiler_error("gold_columns: No schema defined for '" ~ vm_type ~ "." ~ fact_type ~ "'. Check macros/config/gold_schema.sql") }}
  {%- endif -%}
  {{ cols | join(',\n    ') }}
{%- endmacro %}
