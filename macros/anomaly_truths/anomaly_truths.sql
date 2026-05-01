{#
  Anomaly truth-test patterns. Replace elementary.* anomaly framework with
  deterministic SQL. Each macro returns rows on violation; empty set = pass.
  Singular tests in tests/ call these via `{{ macro_call(...) }}`.
#}

{% macro test_volume_no_drop(model_ref, ts_col, lookback_days=30, drop_floor=0.1) %}
    with daily as (
        select date_trunc('day', {{ ts_col }})::date as bucket, count(*) as cnt
        from {{ model_ref }}
        where {{ ts_col }} >= current_date - {{ lookback_days }}
          and date_trunc('day', {{ ts_col }})::date < current_date
        group by 1
    ),
    ranked as (
        select bucket, cnt, row_number() over (order by bucket desc) as rn
        from daily
    ),
    latest as (select cnt as latest_cnt, bucket as latest_bucket from ranked where rn = 1),
    baseline as (select median(cnt) as med, count(*) as n from ranked where rn between 2 and {{ lookback_days }})
    select l.latest_bucket, l.latest_cnt, b.med as baseline_med, b.med * {{ drop_floor }} as drop_floor
    from latest l cross join baseline b
    where b.n > 0 and b.med > 0 and l.latest_cnt < b.med * {{ drop_floor }}
{% endmacro %}

{% macro test_dim_presence(model_ref) %}
    select 'empty' as issue where (select count(*) from {{ model_ref }}) = 0
{% endmacro %}

{# Macros below anchor "latest" to the most recent COMPLETED day to avoid
   partial-current-day false positives. A daily incremental can land today's
   data mid-day; comparing today's partial to yesterday's complete generates
   spurious drops/missing-rows/missing-dims. #}

{% macro test_column_no_zeros_when_expected_nonzero(model_ref, ts_col, col, where_extra='') %}
    select count(*) as zero_rows
    from {{ model_ref }}
    where {{ ts_col }} = (
            select max({{ ts_col }}) from {{ model_ref }}
            where date_trunc('day', {{ ts_col }})::date < current_date
        )
      and {{ col }} = 0
      {% if where_extra %} and {{ where_extra }} {% endif %}
    having count(*) > 0
{% endmacro %}

{% macro test_dim_coverage(model_ref, ts_col, dim_col, expected_min_rows=1) %}
    {# Verify each distinct dim_col value present in the trailing 14d window
       (excluding the latest day) still appears in the latest completed day. #}
    with anchor as (
        select max({{ ts_col }}) as latest_ts from {{ model_ref }}
        where date_trunc('day', {{ ts_col }})::date < current_date
    ),
    baseline_dims as (
        select distinct m.{{ dim_col }} as dim_value
        from {{ model_ref }} m, anchor a
        where m.{{ ts_col }} >= a.latest_ts - 14
          and m.{{ ts_col }} <  a.latest_ts
    ),
    latest_dims as (
        select m.{{ dim_col }} as dim_value, count(*) as cnt
        from {{ model_ref }} m, anchor a
        where m.{{ ts_col }} = a.latest_ts
        group by 1
    )
    select b.dim_value, coalesce(l.cnt, 0) as latest_cnt
    from baseline_dims b
    left join latest_dims l using (dim_value)
    where coalesce(l.cnt, 0) < {{ expected_min_rows }}
{% endmacro %}

{% macro test_column_no_missing_when_expected(model_ref, ts_col, col) %}
    select count(*) as missing_rows
    from {{ model_ref }}
    where {{ ts_col }} = (
            select max({{ ts_col }}) from {{ model_ref }}
            where date_trunc('day', {{ ts_col }})::date < current_date
        )
      and {{ col }} is null
    having count(*) > 0
{% endmacro %}
