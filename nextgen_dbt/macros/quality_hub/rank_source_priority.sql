{#
    Quality Hub — emits a SQL CASE expression that maps a source name to its
    priority rank (1-indexed, lowest = highest priority) per the
    `sources_in_priority_order` list in validation_thresholds.yml for a given
    metric. Used by `agg_external_peg_summary` to resolve the primary source
    per (date, chain, contract_address) at query time (master plan §11 A1 +
    Lens B §2.4).

    Args:
      metric            — metric name under modules.external_pegs.metrics (e.g. 'stablecoin_supply')
      dispatch_column   — SQL column reference holding the source name (e.g. 'source')

    Returns a SQL CASE expression. Sources not in the priority list emit NULL
    (callers should treat NULL ranks as ineligible for primary selection).

    Example — produces a fragment like:
      CASE source
        WHEN 'tether_transparency' THEN 1
        WHEN 'coingecko' THEN 2
        WHEN 'defillama' THEN 3
      END
#}

{% macro rank_source_priority(metric, dispatch_column) %}
    {# Reads `var('validation_thresholds')` (mirror of contracts/validation_thresholds.yml). #}
    {% set thresholds = var('validation_thresholds') %}
    {% set sources = thresholds['modules']['external_pegs']['metrics'][metric]['sources_in_priority_order'] %}
    CASE {{ dispatch_column }}
    {% for source_name in sources %}
        WHEN '{{ source_name }}' THEN {{ loop.index }}
    {% endfor %}
    END
{% endmacro %}
