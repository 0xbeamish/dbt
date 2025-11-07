{% test latest_day_complete(model, group_by, date_column, row_condition=None) %}

with filtered as (
  select * from {{ model }}
  where {{ row_condition or '1=1' }}
),
latest as (
  select max({{ date_column }}) as max_date from filtered
),
all_pairs as (
  select {{ group_by | join(', ') }}
  from filtered
  group by {{ group_by | join(', ') }}
),
latest_pairs as (
  select {{ group_by | join(', ') }}
  from filtered, latest
  where {{ date_column }} = latest.max_date
  group by {{ group_by | join(', ') }}
),
missing as (
  select * from all_pairs
  except
  select * from latest_pairs
)
select * from missing  -- rows returned = failures

{% endtest %}