{% test gold_iceberg_row_count_match(model, iceberg_fqn, date_column, hash_columns, float_columns=[], round_precision=2, lookback_days=7, exclude_latest_days=1) %}

{#
  Compares row counts and content hashes between a gold model and its Iceberg
  export table for recent dates. Uses HASH_AGG over specified columns to detect
  structural/categorical drift. Float columns are rounded before hashing to
  avoid false positives from Parquet round-trip precision loss. Excludes the
  most recent N days since the Iceberg sync runs after gold and may lag.

  NOTE: When silver, gold, and Iceberg all share the same lookback window (e.g. 7 days),
  exclude_latest_days only needs to cover the Iceberg sync lag. The sync runs every
  4 hours, so exclude_latest_days=2 is sufficient for same-day coverage.

  Args:
    model: the gold model being tested
    iceberg_fqn: fully qualified Iceberg table name
    date_column: the date column used in both tables
    hash_columns: list of columns to include in the content hash (exact match)
    float_columns: list of float columns to include in hash after rounding (default [])
    round_precision: decimal places for rounding float columns (default 2)
    lookback_days: number of days to look back (default 7)
    exclude_latest_days: number of most recent days to skip (default 1)
#}

{% set gold_fqn = 'PC_DBT_DB.PROD.' ~ model.identifier %}

{% set all_hash_exprs = hash_columns | list %}
{% for col in float_columns %}
  {% do all_hash_exprs.append('round(' ~ col ~ ', ' ~ round_precision ~ ')') %}
{% endfor %}

with gold_stats as (
    select
        {{ date_column }}
        , count(*) as row_count
        , hash_agg({{ all_hash_exprs | join(', ') }}) as content_hash
    from {{ gold_fqn }}
    where {{ date_column }} >= dateadd(day, -{{ lookback_days }}, current_date())
        and {{ date_column }} < dateadd(day, -{{ exclude_latest_days }}, current_date())
    group by {{ date_column }}
),

iceberg_stats as (
    select
        {{ date_column }}
        , count(*) as row_count
        , hash_agg({{ all_hash_exprs | join(', ') }}) as content_hash
    from {{ iceberg_fqn }}
    where {{ date_column }} >= dateadd(day, -{{ lookback_days }}, current_date())
        and {{ date_column }} < dateadd(day, -{{ exclude_latest_days }}, current_date())
    group by {{ date_column }}
),

mismatches as (
    select
        coalesce(g.{{ date_column }}, i.{{ date_column }}) as {{ date_column }}
        , coalesce(g.row_count, 0) as gold_row_count
        , coalesce(i.row_count, 0) as iceberg_row_count
        , g.content_hash as gold_hash
        , i.content_hash as iceberg_hash
    from gold_stats g
    full outer join iceberg_stats i
        on g.{{ date_column }} = i.{{ date_column }}
    where coalesce(g.row_count, 0) != coalesce(i.row_count, 0)
        or g.content_hash is distinct from i.content_hash
)

select * from mismatches

{% endtest %}
