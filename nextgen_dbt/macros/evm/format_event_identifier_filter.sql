{#
    Formats a list of event identifier dicts into a SQL filter clause.

    Each item in event_list is a dict: {"topic_zero": "0x...", "itc": 2}
    representing a unique (topic_zero, indexed_topic_count) pair from the
    events_metadata dimension.

    Three output modes, selected by which optional parameters are provided:

    1. artemis_event_id mode (artemis_event_id_column provided):
       For tables that have artemis_event_id but NOT indexed_topic_count
       (e.g., token_transfers target).
       → artemis_event_id IN (SELECT md5(column1 || '-' || column2::varchar)
                               FROM VALUES ('0x...', 2), ('0x...', 3))

    2. tuple mode (itc_expression provided, no artemis_event_id_column):
       For tables that have both topic_0 and indexed_topic_count (or a
       derivable expression like array_size(topics) - 1).
       → (topic_0, indexed_topic_count) IN (('0x...', 2), ('0x...', 3))

    3. fallback mode (neither provided):
       Extracts topic_zero from dicts and uses flat IN clause.
       → topic_0 IN ('0x...', '0x...')

    The artemis_event_id computation matches dbt_utils.generate_surrogate_key
    formula for non-null inputs: md5(field1 || '-' || field2::varchar).

    Args:
        event_list: List of {"topic_zero": "0x...", "itc": N} dicts
        topic_column: Fully qualified column reference (e.g., 'topic_0', 'e.topic_0')
        itc_expression: Column or expression for indexed_topic_count
            (e.g., 'indexed_topic_count', 'array_size(topics) - 1')
        artemis_event_id_column: Column for artemis_event_id
            (e.g., 'dbt_internal_dest.artemis_event_id')

    Returns:
        SQL boolean expression suitable for use in OR chains.
        Returns '1=0' for empty lists (false, no-op in OR chains).
#}

{% macro format_event_identifier_filter(event_list, topic_column, itc_expression=none, artemis_event_id_column=none) %}
    {%- if event_list | length > 0 and event_list[0] is string -%}
        {{ exceptions.raise_compiler_error("fully_backfill_events must be list of dicts [{topic_zero: '0x...', itc: 2}], not plain strings") }}
    {%- elif event_list | length == 0 -%}
        1=0
    {%- elif artemis_event_id_column is not none -%}
        {#- artemis_event_id mode: compute md5 at query time via VALUES -#}
        {{ artemis_event_id_column }} IN (
            SELECT md5(column1 || '-' || column2::varchar)
            FROM VALUES
            {%- for event in event_list %}
                ('{{ event.topic_zero }}', {{ event.itc }})
                {%- if not loop.last %},{% endif %}
            {%- endfor %}
        )
    {%- elif itc_expression is not none -%}
        {#- tuple mode: (topic_0, itc) IN (tuples) -#}
        ({{ topic_column }}, {{ itc_expression }}) IN (
            {%- for event in event_list %}
                ('{{ event.topic_zero }}', {{ event.itc }})
                {%- if not loop.last %},{% endif %}
            {%- endfor %}
        )
    {%- else -%}
        {#- fallback: flat topic_0 IN clause -#}
        {{ topic_column }} IN (
            {%- for event in event_list %}
                '{{ event.topic_zero }}'
                {%- if not loop.last %},{% endif %}
            {%- endfor %}
        )
    {%- endif -%}
{% endmacro %}
