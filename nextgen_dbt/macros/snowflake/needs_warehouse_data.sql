{% macro needs_warehouse_data() %}
    {#- Broad guard: returns true when dbt is performing any real warehouse operation
        (run, test, or build). Use before run_query() calls in test macros or anywhere
        that needs warehouse access but should NOT fire during `dbt compile` or `dbt parse`.

        Allows: dbt run, dbt test, dbt build
        Blocks: dbt compile, dbt parse, dbt docs generate -#}
    {{ return(execute and flags.WHICH in ('run', 'test', 'build')) }}
{% endmacro %}
