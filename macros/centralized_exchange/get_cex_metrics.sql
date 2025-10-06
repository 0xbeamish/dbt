{% macro get_cex_metrics(cex) %}

select
    date
    , sum(volume_usd) as spot_volume
from {{ ref("fact_centralized_exchange_ohlcv_usd_priced") }}
where market = '{{cex}}'
group by 1
{% endmacro %}