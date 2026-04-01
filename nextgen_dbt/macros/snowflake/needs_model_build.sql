{% macro needs_model_build() %}
    {#- Narrow guard: returns true only when dbt is materializing models (run or build).
        Use before run_query() calls in model execute blocks and detection macros that
        only matter when tables are actually being written — not during tests or compiles.

        Allows: dbt run, dbt build
        Blocks: dbt test, dbt compile, dbt parse, dbt docs generate -#}
    {{ return(execute and flags.WHICH in ('run', 'build')) }}
{% endmacro %}
