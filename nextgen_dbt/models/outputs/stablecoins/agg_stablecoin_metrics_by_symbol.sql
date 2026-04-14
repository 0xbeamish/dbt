{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="stablecoin_metrics_by_symbol",
    materialized="incremental",
    unique_key=["block_date", "symbol"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date"],
    database="GOLD",
    schema="STABLECOINS",
    group="outputs"
) }}

-- OUTPUTS.STABLECOINS: Daily stablecoin metrics by symbol
-- Grain: (block_date, symbol)
-- Rolls up all chains within each symbol (cross-chain totals per stablecoin).

select
    t.block_date,
    t.symbol,

    count(distinct t.from_address) as stablecoin_dau,
    sum(t.amount_usd) as stablecoin_transfer_volume,
    count(distinct t.tx_hash) as stablecoin_daily_txns,
    case
        when count(distinct t.tx_hash) > 0
        then sum(t.amount_usd) / count(distinct t.tx_hash)
        else 0
    end as stablecoin_avg_txn_value

from {{ ref("fact_stablecoin_transfers") }} t
where {{ build_date_cte_filter(date_column='t.block_date', lookback_days=lookback_days) }}
group by t.block_date, t.symbol
