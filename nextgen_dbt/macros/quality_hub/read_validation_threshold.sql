{#
    Quality Hub — scalar threshold lookup.

    Walks the validation_thresholds.yml tree at compile time and returns the
    leaf value. Use when the grain key is a Jinja value (known at parse time),
    not a column reference. For per-row dispatch on a column value, use
    `build_threshold_case_expr` instead.

    Args:
      module        — top-level key under `modules:` (e.g. 'migration_validation', 'external_pegs')
      signal_path   — dot-separated key path under the module (e.g. 'a_c_agreement', 'null_rate.token_symbol')
      grain_key     — leaf threshold key (e.g. 'warn_below', 'fail_above', 'warn_relative')

    Returns the literal threshold value. Compile-time expansion — no warehouse round-trip.

    Example:
      {{ read_validation_threshold('migration_validation', 'null_rate.token_symbol', 'fail_above') }}
        → 0.01

    Error behavior: a missing module / signal_path / grain_key raises a Jinja KeyError at
    `dbt parse` / `dbt compile` time (NOT silently at run time). This is intentional — fail
    loud during iterative development. No `default()` guard.

    Cross-ref: Lens B §2.2, master plan §11 A1+A2 for current shape of validation_thresholds.yml.
#}

{% macro read_validation_threshold(module, signal_path, grain_key) %}
    {# Source of truth at compile time is `var('validation_thresholds')` in dbt_project.yml.
       The same values are mirrored in nextgen_dbt/contracts/validation_thresholds.yml for the
       hub app's runtime fetch. Keep the two in sync until a unified loader lands (PR follow-up). #}
    {% set thresholds = var('validation_thresholds') %}
    {% set ns = namespace(walk=thresholds['modules'][module]) %}
    {% for segment in signal_path.split('.') %}
        {% set ns.walk = ns.walk[segment] %}
    {% endfor %}
    {{ return(ns.walk[grain_key]) }}
{% endmacro %}
