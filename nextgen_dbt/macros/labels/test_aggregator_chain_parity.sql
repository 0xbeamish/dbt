{% test aggregator_chain_parity(model, children) %}
    {# Asserts model's row count equals the sum of children's row counts.
       Usage:
         tests:
           - aggregator_chain_parity:
               children:
                 - ref('gold_flipside_application_ethereum')
                 - ref('gold_flipside_application_base')
                 - ...
       Fails if the two totals differ (e.g., a chain was enabled in dbt_project.yml
       but not added to the _all UNION, or vice versa).
    #}

    {% if children | length == 0 %}
    {{ exceptions.raise_compiler_error("aggregator_chain_parity: 'children' list must not be empty") }}
    {% endif %}

    with aggregator_count as (
        select count(*) as n from {{ model }}
    ),
    children_count as (
        select sum(n) as n from (
            {% for child in children %}
            select count(*) as n from {{ child }}
            {% if not loop.last %}union all{% endif %}
            {% endfor %}
        ) as child_counts
    )
    select
        a.n as aggregator_rows,
        c.n as children_rows
    from aggregator_count a
    cross join children_count c
    where a.n <> c.n
{% endtest %}
