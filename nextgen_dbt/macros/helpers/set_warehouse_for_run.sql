{% macro set_warehouse_for_run(incremental_warehouse, full_refresh_warehouse) %}
    {#-
        Pre-hook to set warehouse based on run mode at RUNTIME (not parse-time).

        This avoids partial parsing cache issues with flags.FULL_REFRESH.

        Usage in model:
            {{ config(
                pre_hook="{{ set_warehouse_for_run('SMALL', 'XL') }}"
            ) }}
    -#}
    {% if flags.FULL_REFRESH %}
        USE WAREHOUSE {{ full_refresh_warehouse }};
    {% else %}
        USE WAREHOUSE {{ incremental_warehouse }};
    {% endif %}
{% endmacro %}
