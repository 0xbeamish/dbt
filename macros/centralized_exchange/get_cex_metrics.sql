{% macro get_cex_metrics(cex) %}

select
    date
    , sum(volume_usd) as spot_volume
from {{ ref("fact_centralized_exchange_ohlcv_usd_priced") }}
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