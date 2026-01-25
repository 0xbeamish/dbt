{% macro filter_null_metrics(source_ctes) %}
{#
    Generates a WHERE clause condition to filter out rows where no source CTE contributed data.

    This is useful for ez_*_metrics_by* tables that use a date spine cross-joined with dimensions.
    After left-joining fact tables, rows where no CTE matched should be excluded.

    IMPORTANT: This macro requires using explicit ON joins instead of USING joins.
    With USING, join columns are coalesced and we can't tell which source matched.
    With ON, cte.date will be NULL if that CTE didn't have a matching row.

    Args:
        source_ctes: list of CTE alias names that are left-joined to the date spine

    Example usage:
        FROM date_spine
        LEFT JOIN tvl_by_pool
            ON date_spine.date = tvl_by_pool.date
            AND date_spine.pool = tvl_by_pool.pool
        LEFT JOIN trading_volume_pool
            ON date_spine.date = trading_volume_pool.date
            AND date_spine.pool = trading_volume_pool.pool
        WHERE {{ filter_null_metrics(['tvl_by_pool', 'trading_volume_pool']) }}

        -- Generates:
        WHERE (
            tvl_by_pool.date IS NOT NULL
            OR trading_volume_pool.date IS NOT NULL
        )
#}
{%- if source_ctes | length == 0 -%}
    {{ exceptions.raise_compiler_error("filter_null_metrics requires at least one CTE in source_ctes") }}
{%- endif -%}
(
    {%- for cte in source_ctes %}
    {{ cte }}.date IS NOT NULL
    {%- if not loop.last %} OR{% endif -%}
    {%- endfor %}
)
{% endmacro %}
