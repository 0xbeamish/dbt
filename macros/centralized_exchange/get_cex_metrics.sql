{% macro get_cex_metrics(cex) %}

select
    date
    , sum(volume_usd) as spot_volume
from {{ ref("fact_centralized_exchange_ohlcv_usd_priced") }}
where market = '{{cex}}'
group by 1
{% endmacro %}

{% macro get_cex_spot_trades(cex) %}

select
    date
    , sum(total_trades) as trade_count
from {{ ref("fact_centralized_exchange_ohlcv_cleaned") }}
where market = '{{cex}}'
group by 1

{% endmacro %}

{% macro get_cex_futures_metrics(cex) %}

select
    date
    , sum(volume_usd) as perp_volume
from {{ ref("fact_centralized_exchange_futures_ohlcv_usd_priced") }}
where market = '{{cex}}'
group by 1
{% endmacro %}

{% macro get_cex_futures_oi_metrics(cex) %}

select
    date
    , market
    , sum(close_quote) as open_interest
from {{ ref("fact_centralized_exchange_futures_oi_cleaned") }}
where market = '{{cex}}'
group by 1, 2
{% endmacro %}

{% macro get_cex_futures_oi_metrics_by_token(cex) %}

select
    date
    , market
    , index_underlying as token
    , sum(close_quote) as open_interest
from {{ ref("fact_centralized_exchange_futures_oi_cleaned") }}
where market = '{{cex}}'
group by 1, 2, 3
{% endmacro %}