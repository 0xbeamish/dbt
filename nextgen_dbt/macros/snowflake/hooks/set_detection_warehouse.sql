{#
    Set warehouse for compile-time detection queries.

    Detection queries (run_query() inside {% if execute %} blocks) execute during
    Jinja rendering, BEFORE pre_hook fires. Without this, detection runs on whatever
    warehouse was last active — often the default SMALL warehouse.

    Call this as the first run_query() inside the detection block.

    Respects override_warehouse var for consistency with dynamic_warehouse_prehook.

    Usage:
        {% if is_incremental() and needs_model_build() %}
            {{ set_detection_warehouse('NEXTGEN_EVM_LARGE') }}
            ... detection queries ...
        {% endif %}
#}

{% macro set_detection_warehouse(default_warehouse) %}
    {%- do run_query("USE WAREHOUSE " ~ var('override_warehouse', default_warehouse)) -%}
{% endmacro %}
