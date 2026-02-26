{% test silver_gold_row_count_match(model, silver_model, date_column, hash_columns, float_columns=[], round_precision=2, lookback_days=7) %}

{#
  Compares row counts and content hashes between a silver source model and its
  gold passthrough for recent dates. Catches incremental window mismatches where
  the gold layer falls behind, duplicates, or has stale values from silver.

  Always queries PROD tables regardless of dev/prod target.

  Args:
    model: the gold model being tested
    silver_model: the upstream silver model ref name
    date_column: the date column used in both models
    hash_columns: list of columns to include in the content hash (exact match)
    float_columns: list of float columns to include in hash after rounding (default [])
    round_precision: decimal places for rounding float columns (default 2)
    lookback_days: number of days to look back (default 7)
#}

{% set gold_fqn = 'PC_DBT_DB.PROD.' ~ model.identifier %}
{% set silver_fqn = 'PC_DBT_DB.PROD.' ~ silver_model %}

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
    group by {{ date_column }}
),

silver_stats as (
    select
        {{ date_column }}
        , count(*) as row_count
        , hash_agg({{ all_hash_exprs | join(', ') }}) as content_hash
    from {{ silver_fqn }}
    where {{ date_column }} >= dateadd(day, -{{ lookback_days }}, current_date())
    group by {{ date_column }}
),

mismatches as (
    select
        coalesce(g.{{ date_column }}, s.{{ date_column }}) as {{ date_column }}
        , coalesce(g.row_count, 0) as gold_rows
        , coalesce(s.row_count, 0) as silver_rows
        , g.content_hash as gold_hash
        , s.content_hash as silver_hash
    from gold_stats g
    full outer join silver_stats s
        on g.{{ date_column }} = s.{{ date_column }}
    where coalesce(g.row_count, 0) != coalesce(s.row_count, 0)
        or g.content_hash is distinct from s.content_hash
)

select * from mismatches

{% endtest %}
