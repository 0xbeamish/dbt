{% macro get_artemis_chain_id_map() %}
    {# Centralized map of Chain Names to Artemis IDs #}
    {{ return({
        'ethereum': 'f38cb808e213b4972ff42b8af9a04bf6',
        'kaia': 'd9545e96092966f6949d02c0f0bddc3b',
        'abstract': 'f620499289ab02abf7a0b2c061ea3789'
    }) }}
{% endmacro %}