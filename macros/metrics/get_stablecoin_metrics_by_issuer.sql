{% macro get_stablecoin_metrics_by_issuer(list_stablecoin_symbols, artemis_id, backfill_date=None) %}
with mau as (
    select
            date_granularity as date
            , '{{ artemis_id }}' as artemis_id
            , SUM(stablecoin_dau) as stablecoin_mau
            , SUM(artemis_stablecoin_dau) as artemis_stablecoin_mau
            , SUM(p2p_stablecoin_dau) as p2p_stablecoin_mau
    from {{ ref("agg_monthly_stablecoin_breakdown_symbol") }}
    where symbol in (
                {% for symbol in list_stablecoin_symbols %}
    '{{ symbol }}' {% if not loop.last %},{% endif %}
                {% endfor %}
            )
    group by date 
)
, daily_metrics as (
select 
        date_granularity as date
        , '{{ artemis_id }}' as artemis_id
        , SUM(stablecoin_transfer_volume) as stablecoin_transfer_volume
        , SUM(stablecoin_daily_txns) as stablecoin_txns
        , SUM(stablecoin_dau) as stablecoin_dau 
        , SUM(artemis_stablecoin_transfer_volume) as artemis_stablecoin_transfer_volume
        , SUM(artemis_stablecoin_daily_txns) as artemis_stablecoin_txns
        , SUM(artemis_stablecoin_dau) as artemis_stablecoin_dau
        , SUM(p2p_stablecoin_transfer_volume) as p2p_stablecoin_transfer_volume
        , SUM(p2p_stablecoin_daily_txns) as p2p_stablecoin_txns
        , SUM(p2p_stablecoin_dau) as p2p_stablecoin_dau
        , SUM(stablecoin_tokenholder_count) as stablecoin_tokenholder_count
        , SUM(p2p_stablecoin_tokenholder_count) as p2p_stablecoin_tokenholder_count
        , SUM(p2p_stablecoin_supply) as p2p_stablecoin_total_supply
        , SUM(stablecoin_supply) as stablecoin_total_supply
from {{ ref("agg_daily_stablecoin_breakdown_symbol") }}
where symbol in (
            {% for symbol in list_stablecoin_symbols %}
'{{ symbol }}' {% if not loop.last %},{% endif %}
            {% endfor %}
        )
group by date 
)
select
    daily_metrics.date
    , daily_metrics.artemis_id as artemis_id
    , stablecoin_transfer_volume
    , stablecoin_txns
    , stablecoin_dau
    , stablecoin_mau
    , artemis_stablecoin_transfer_volume
    , artemis_stablecoin_txns
    , artemis_stablecoin_dau
    , artemis_stablecoin_mau
    , p2p_stablecoin_transfer_volume
    , p2p_stablecoin_txns
    , p2p_stablecoin_dau
    , p2p_stablecoin_mau
    , stablecoin_tokenholder_count
    , p2p_stablecoin_tokenholder_count
    , p2p_stablecoin_total_supply
    , stablecoin_total_supply
-- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from daily_metrics
left join mau on daily_metrics.date = mau.date
where true
{{ ez_metrics_incremental("daily_metrics.date", backfill_date) }}
and daily_metrics.date < to_date(sysdate())
{% endmacro %}