{#
    Backfill Targets Bridge: materializes all backfill scopes into a session temp table.

    Both CTE filter and pred filter (or MERGE ON clause) reference this table
    via SQL subquery — making it the single source of truth for "which data
    needs historical backfill."

    WHY THIS EXISTS (same rationale as create_detected_events_bridge):
      dbt's config() is a no-op at run time. incremental_predicates are locked
      at parse time. This temp table bridges the gap: created at execute time
      (Phase 1b), referenced via SQL subquery at query time (Phase 3).

    COMBINES MULTIPLE SOURCES:
      - fully_backfill_chains: from var (user-specified) + auto-detected new chains
      - fully_backfill_contracts: from var (user-specified) + future auto-detection
      - fully_backfill_addresses: from var (user-specified)

    Always creates the table (empty if no targets) so downstream subqueries
    never hit a missing table during incremental runs.

    Usage (in model execute block, after detection):
        {{ create_backfill_targets_bridge(
            '_ab_backfill_targets',
            fully_backfill_chains,
            fully_backfill_contracts,
            fully_backfill_addresses
        ) }}
#}

{% macro create_backfill_targets_bridge(table_name, chains=[], contracts=[], addresses=[]) %}
    {% set all_targets = [] %}
    {% for chain in chains %}
        {% do all_targets.append("('chain', '" ~ chain | lower ~ "')") %}
    {% endfor %}
    {% for contract in contracts %}
        {% do all_targets.append("('contract', '" ~ contract | lower ~ "')") %}
    {% endfor %}
    {% for addr in addresses %}
        {% do all_targets.append("('address', '" ~ addr | lower ~ "')") %}
    {% endfor %}

    {% if all_targets | length > 0 %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " AS SELECT column1::VARCHAR AS backfill_type, column2::VARCHAR AS backfill_value"
            ~ " FROM VALUES " ~ all_targets | join(", ")
        ) %}
    {% else %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " (backfill_type VARCHAR, backfill_value VARCHAR)"
        ) %}
    {% endif %}
{% endmacro %}
