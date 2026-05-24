{#
    Generates CASE SQL for token transfer field extraction.

    Uses token_transfer_extraction_config() rules keyed by event_type.
    Produces a CASE statement that maps event_type → extraction expression.

    Args:
        field: Which extraction field to generate ('from_expr', 'to_expr', 'amount_expr')
        rules: Dict from token_transfer_extraction_config()

    Usage:
        {% set rules = token_transfer_extraction_config() %}
        {{ build_token_transfer_extraction('from_expr', rules) }} as from_address_raw
#}

{% macro build_token_transfer_extraction(field, rules) %}
    CASE
        {% for event_type, rule in rules.items() %}
        WHEN event_type = '{{ event_type }}' THEN {{ rule[field] }}
        {% endfor %}
        ELSE NULL
    END
{% endmacro %}
