{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="stablecoin_metrics_by_chain_symbol",
    materialized="incremental",
    unique_key=["block_date", "chain", "symbol"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date", "chain"],
    database="GOLD",
    schema="STABLECOINS",
    group="outputs"
) }}

-- OUTPUTS.STABLECOINS: Daily stablecoin metrics by chain + symbol
-- Grain: (block_date, chain, symbol)
-- Aggregated from fact_stablecoin_transfers with chain metadata join.

select
    t.block_date,
    c.chain as chain,
    c.display_name as chain_display_name,
    t.symbol,
    t.vm_type,

    count(distinct t.from_address) as stablecoin_dau,
    sum(t.amount_usd) as stablecoin_transfer_volume,
    count(distinct t.tx_hash) as stablecoin_daily_txns,
    case
        when count(distinct t.tx_hash) > 0
        then sum(t.amount_usd) / count(distinct t.tx_hash)
        else 0
    end as stablecoin_avg_txn_value

from {{ ref("fact_stablecoin_transfers") }} t
left join {{ ref("gold_chains_metadata") }} c
    on t.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
where {{ build_date_cte_filter(date_column='t.block_date', lookback_days=lookback_days) }}
group by t.block_date, c.chain, c.display_name, t.symbol, t.vm_type
