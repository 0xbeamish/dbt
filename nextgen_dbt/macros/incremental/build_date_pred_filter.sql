{% macro build_date_pred_filter(lookback_days=3, date_column='block_date') %}
    {#-
        Builds simple date-based incremental predicate for MERGE operations.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        This is a simplified version of build_chain_date_pred_filter without
        forced chain logic. Use for simple raw/bronze/silver/gold models.

        Args:
            lookback_days: Number of days to look back (will add +1 buffer)
            date_column: Name of the date column to filter on (default: 'block_date')

        Returns:
            SQL predicate string with dbt_internal_dest prefix

        Usage:
            {% set lookback_days = var('lookback_days', 3) %}

            {{ config(
                incremental_predicates=[
                    build_date_pred_filter(lookback_days, 'block_timestamp')
                ]
            ) }}

        Note:
            Inside config(), you're already in Jinja context. Call macros directly
            without quotes or {{ }} wrapper.

        Example Output (lookback_days=3):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())

        Example Output (lookback_days=7, date_column='block_timestamp'):
            dbt_internal_dest.block_timestamp >= dateadd(day, -8, sysdate())

        Note:
            The +1 buffer on lookback_days provides safety margin for:
            - Clock skew between data sources
            - Timezone boundary issues
            - Late-arriving data
    -#}
    {%- do return("dbt_internal_dest." ~ date_column ~ " >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}
{% endmacro %}
