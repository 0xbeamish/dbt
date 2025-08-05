{% macro get_stablecoin_metrics_by_chain(chain, backfill_date=None) %}
select 
    date
    , sum(stablecoin_transfer_volume) as stablecoin_transfer_volume
    , sum(stablecoin_daily_txns) as stablecoin_txns
    , count(distinct case when stablecoin_transfer_volume > 0 then address end) as stablecoin_dau 

    , sum(artemis_stablecoin_transfer_volume) as artemis_stablecoin_transfer_volume
    , sum(artemis_stablecoin_daily_txns) as artemis_stablecoin_txns
    , count(distinct case when artemis_stablecoin_transfer_volume > 0 then address end) as artemis_stablecoin_dau

    , sum(p2p_stablecoin_transfer_volume) as p2p_stablecoin_transfer_volume
    , sum(p2p_stablecoin_daily_txns) as p2p_stablecoin_txns
    , count(distinct case when p2p_stablecoin_transfer_volume > 0 then address end) as p2p_stablecoin_dau

    , count(distinct case when stablecoin_supply > 0 then address end) as stablecoin_tokenholder_count
    , count(distinct case when stablecoin_supply > 0 and is_wallet = 1 then address end) as p2p_stablecoin_tokenholder_count

    , sum(case when is_wallet = 1 then stablecoin_supply else 0 end) as p2p_stablecoin_total_supply
    , sum(stablecoin_supply) as stablecoin_total_supply
from {{ ref("ez_" ~ chain ~ "_stablecoin_metrics_by_address_with_labels") }}
where true
{{ ez_metrics_incremental("date", backfill_date) }}
and date < to_date(sysdate())
group by 1
{% endmacro %}