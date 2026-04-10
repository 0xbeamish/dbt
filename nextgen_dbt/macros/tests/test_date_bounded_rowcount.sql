{% test date_bounded_rowcount(model, compare_model, date_column='block_timestamp', lookback_days=7) %}

{{ config(fail_calc = 'sum(coalesce(diff_count, 0))') }}

{%- if not execute -%}
    {{ return('') }}
{% endif %}

with a as (
    select count(*) as count_a
    from {{ model }}
    where {{ date_column }} >= dateadd(day, -{{ lookback_days }}, current_date())
      and {{ date_column }} < current_date()
),
b as (
    select count(*) as count_b
    from {{ compare_model }}
    where {{ date_column }} >= dateadd(day, -{{ lookback_days }}, current_date())
      and {{ date_column }} < current_date()
),
final as (
    select
        count_a,
        count_b,
        abs(count_a - count_b) as diff_count
    from a
    cross join b
)

select * from final

{% endtest %}
