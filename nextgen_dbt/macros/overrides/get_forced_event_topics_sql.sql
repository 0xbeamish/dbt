{% macro get_forced_event_topics_sql(event_topic_list) %}
    {#-
        Returns SQL IN clause values for forced event topics.

        This macro formats a list of topic_0 hashes into a comma-separated quoted string
        suitable for use in SQL IN clauses.

        Args:
            event_topic_list: List of topic_0 hashes (e.g., ["0xddf252ad...", "0xabc123..."])

        Returns:
            Comma-separated quoted values for IN clause
            If list is empty, returns: SELECT NULL::VARCHAR WHERE FALSE

        Usage:
            -- In CASE statement:
            when e.topic_0 in ({{ get_forced_event_topics_sql(fully_backfill_events) }}) then 'FORCED_EVENT'

            -- In WHERE clause:
            OR topic_0 IN ({{ get_forced_event_topics_sql(fully_backfill_events) }})

        Example Output (when event_topic_list = ["0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"]):
            '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'

        Example Output (when event_topic_list = ["0xabc...", "0xdef..."]):
            '0xabc...','0xdef...'

        Example Output (when event_topic_list = []):
            SELECT NULL::VARCHAR WHERE FALSE
    -#}
    {% if event_topic_list|length > 0 %}
        {{ "'" + event_topic_list|join("','") + "'" }}
    {% else %}
        SELECT NULL::VARCHAR WHERE FALSE
    {% endif %}
{% endmacro %}
