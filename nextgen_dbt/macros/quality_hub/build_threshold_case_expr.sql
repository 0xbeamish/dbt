{#
    Quality Hub — per-row threshold dispatch via SQL CASE expression.

    Reads a threshold sub-tree from validation_thresholds.yml at compile time and
    emits a SQL CASE expression that dispatches on a column value at run time.
    Use when grain (e.g. metric name, universe, chain bucket) varies per row in
    the same model. For scalar lookups where the grain key is Jinja-known, use
    `read_validation_threshold` instead.

    Args:
      module           — top-level key under `modules:` (e.g. 'external_pegs')
      key_path         — dot-separated path to the dispatch parent (e.g. 'metrics')
      threshold_field  — leaf field to read at each grain key (e.g. 'warn_relative')
      dispatch_column  — SQL column reference to dispatch on (e.g. 'p.metric')

    Returns a SQL CASE expression. ELSE NULL is implicit for unmatched values.

    Example — produces a fragment like:
      CASE p.metric
        WHEN 'stablecoin_supply' THEN 0.05
      END

    Error behavior: a missing module / key_path raises a Jinja KeyError at parse / compile time.
    A missing threshold_field on a child block is silently skipped (the WHEN is omitted) so the
    macro is safe to call across heterogeneous blocks (e.g. `direction` exists on one entry but
    not its siblings). No `default()` guard on the path itself.

    Cross-ref: Lens B §2.4, master plan §11 A1.
#}

{% macro build_threshold_case_expr(module, key_path, threshold_field, dispatch_column) %}
    {# Reads `var('validation_thresholds')` (mirror of contracts/validation_thresholds.yml). #}
    {% set thresholds = var('validation_thresholds') %}
    {% set ns = namespace(walk=thresholds['modules'][module]) %}
    {% for segment in key_path.split('.') %}
        {% set ns.walk = ns.walk[segment] %}
    {% endfor %}
    CASE {{ dispatch_column }}
    {% for grain_key, threshold_block in ns.walk.items() %}
        {% if threshold_block is mapping and threshold_block.get(threshold_field) is not none %}
        {% set threshold_value = threshold_block[threshold_field] %}
        WHEN '{{ grain_key }}' THEN {% if threshold_value is string %}'{{ threshold_value }}'{% else %}{{ threshold_value }}{% endif %}
        {% endif %}
    {% endfor %}
    END
{% endmacro %}
