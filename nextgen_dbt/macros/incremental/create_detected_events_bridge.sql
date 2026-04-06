{#
    Detection Bridge: materializes backfill events into a session temp table.

    Both CTE and pred filter reference this table via SQL subquery — making it
    the single source of truth for "which events need historical backfill."

    WHY THIS EXISTS:
      dbt's config() is a no-op at run time (RuntimeConfigObject returns "").
      incremental_predicates are locked at parse time, when detected_event_topics = [].
      The CTE filter renders at execute time (correct), but the pred filter uses
      the parse-time value (missing detected events).

      This temp table bridges the gap: created at execute time (Phase 1b),
      referenced by both filters via SQL subquery evaluated at query time
      (Phase 3a CTAS, Phase 3b DELETE).

    COMBINES TWO SOURCES:
      - manual_backfill_events: from fully_backfill_events var (user-specified)
      - detected_events: from execute-time dim detection (auto-discovered)

    Always creates the table (empty if no events) so downstream subqueries
    never hit a missing table during incremental runs.

    Usage (in model execute block, after detection):
        {{ create_detected_events_bridge(
            '_de_detected_events',
            fully_backfill_events,
            detected_event_topics
        ) }}
#}

{% macro create_detected_events_bridge(table_name, manual_backfill_events, detected_events) %}
    {% set all_events = manual_backfill_events + (detected_events | list) %}
    {% if all_events | length > 0 %}
        {% set values_list = [] %}
        {% for evt in all_events %}
            {% do values_list.append("('" ~ evt.topic_zero ~ "', " ~ evt.itc ~ ")") %}
        {% endfor %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " AS SELECT column1::VARCHAR AS topic_zero, column2::NUMBER AS indexed_topic_count"
            ~ " FROM VALUES " ~ values_list | join(", ")
        ) %}
    {% else %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " (topic_zero VARCHAR, indexed_topic_count NUMBER)"
        ) %}
    {% endif %}
{% endmacro %}
