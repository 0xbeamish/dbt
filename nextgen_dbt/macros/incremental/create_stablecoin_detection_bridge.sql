{#
    Stablecoin Detection Bridge: materializes backfill mint addresses into a session temp table.

    Both CTE and pred filter reference this table via SQL subquery — making it
    the single source of truth for "which stablecoin mints need historical backfill."

    WHY THIS EXISTS (same rationale as create_detected_events_bridge):
      dbt's config() is a no-op at run time. incremental_predicates are locked
      at parse time when detected_mints = []. This temp table bridges the gap:
      created at execute time, referenced via SQL subquery at query time.

    COMBINES TWO SOURCES:
      - manual_backfill_mints: from fully_backfill_mints var (user-specified)
      - detected_mints: from execute-time dim detection (auto-discovered)

    Always creates the table (empty if no mints) so downstream subqueries
    never hit a missing table during incremental runs.

    Usage (in model execute block, after detection):
        {{ create_stablecoin_detection_bridge(
            '_sc_detected_mints',
            fully_backfill_mints,
            detected_mints
        ) }}
#}

{% macro create_stablecoin_detection_bridge(table_name, manual_backfill_mints, detected_mints) %}
    {% set all_mints = manual_backfill_mints + (detected_mints | list) %}
    {% if all_mints | length > 0 %}
        {% set values_list = [] %}
        {% for mint in all_mints %}
            {% do values_list.append("('" ~ mint ~ "')") %}
        {% endfor %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " AS SELECT column1::VARCHAR AS mint_address"
            ~ " FROM VALUES " ~ values_list | join(", ")
        ) %}
    {% else %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " (mint_address VARCHAR)"
        ) %}
    {% endif %}
{% endmacro %}
