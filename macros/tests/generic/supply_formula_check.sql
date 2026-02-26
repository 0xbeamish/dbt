{% test supply_formula_check(model, date_column='date', tolerance=0.01, lookback_days=7) %}

{#
  Validates the supply formula invariant:
    net_circulation_usd = native_usd - not_issued_usd + bridged_usd

  Any row where the absolute difference exceeds `tolerance` is a failure.
  Only checks the last `lookback_days` days of data to keep the scan small.
#}

with recent_data as (
    select
        {{ date_column }}
        , chain_name
        , asset_id
        , native_usd
        , not_issued_usd
        , bridged_usd
        , net_circulation_usd
    from {{ model }}
    where {{ date_column }} >= dateadd(day, -{{ lookback_days }}, current_date())
),

violations as (
    select *
    from recent_data
    where abs(net_circulation_usd - (native_usd - not_issued_usd + bridged_usd)) > {{ tolerance }}
)

select * from violations

{% endtest %}
