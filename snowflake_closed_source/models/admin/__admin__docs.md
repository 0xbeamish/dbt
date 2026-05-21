{% docs cmp_date %}
Period-end date this row's flag corresponds to — the universal pairing key
for joining flag rows with their `_datapoints` companions across every
insights model.

Value depends on the model + row branch:
- Streak / decline / accel models: `cmp_date = period_end_date` (same value, both crypto and equity).
- ATH/ATL crypto rows: computed from `(horizon, new_date)` via the `horizon_period_end` macro.
- ATH/ATL equity rows: `cmp_date = period_end_date` (the fiscal close).
- Feeder models (`agg_trend_period_data`, `agg_extreme_period_data`): computed from `(horizon, period_start)` via the same macro.

Always non-null on every row.
{% enddocs %}
