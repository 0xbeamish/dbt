{% macro build_date_pred_filter(lookback_days=3, date_column='block_date') %}
    {#-
        Builds simple date-based incremental predicate for MERGE operations.
        Uses dbt_internal_dest alias required for incremental_predicates config.

        This is a simplified version of build_chain_date_pred_filter without
        backfill chain logic. Use for simple raw/bronze/silver/gold models.

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to scan all target data.

        Args:
            lookback_days: Number of days to look back (will add +1 buffer), or none for all data
            date_column: Name of the date column to filter on (default: 'block_date')

        Returns:
            SQL predicate string with dbt_internal_dest prefix
            Or 1=1 when lookback_days is none

        Usage:
            {% set lookback_days = get_lookback_days() %}

            {{ config(
                incremental_predicates=[
                    build_date_pred_filter(lookback_days, 'block_timestamp')
                ]
            ) }}

        Note:
            Inside config(), you're already in Jinja context. Call macros directly
            without quotes or {{ }} wrapper.

        Example Output (lookback_days=3):
            dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)

        Example Output (lookback_days=7, date_column='block_timestamp'):
            dbt_internal_dest.block_timestamp >= dateadd(day, -8, sysdate()::date)

        Example Output (lookback_days=none, i.e. --full-refresh):
            1=1

        Note:
            The +1 buffer on lookback_days provides safety margin for:
            - Clock skew between data sources
            - Timezone boundary issues
            - Late-arriving data
    -#}
    {%- if lookback_days is none -%}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- do return("dbt_internal_dest." ~ date_column ~ " >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}
    {%- endif -%}
{% endmacro %}
