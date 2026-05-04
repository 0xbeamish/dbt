{#
    Equity-system constants — single source of truth for the literal values
    that appear in the equities branch of the insights flag system.

    These macros emit raw SQL fragments (string literals or numbers) so they
    can be inlined into both Snowflake SQL and Jinja control flow.

    Why constants:
    - Removes magic strings (`'equity'`, `'quarterly'`, etc.) repeated across
      ~15 call sites
    - Removes magic numbers (min-quarters threshold) repeated across 3 call sites
    - Single edit point if any of these conventions change

    Add new constants here rather than hardcoding repeated literals downstream.
#}

{% macro equity_domain() %}'equity'{% endmacro %}

{% macro equity_horizon() %}'quarterly'{% endmacro %}

{% macro equity_metric_type() %}'snapshot'{% endmacro %}

{% macro equity_default_unit() %}'CURRENCY'{% endmacro %}

{% macro equity_min_quarters() %}3{% endmacro %}

{% macro equity_group_cols() %}
    {#  Returns a Python list (via return()) so it can be passed as the
        group_cols arg to detect_equity_* macros. The other constants in this
        file emit text; this one emits a value. #}
    {{ return(['domain', 'entity_id', 'metric_name']) }}
{% endmacro %}
