{#
    Records lump-sum LINK payments to node operators on the day they occur.
    Previously this macro amortized payments across inter-payment days, but
    downstream models (ez_chainlink_metrics, _by_chain, _by_token) aggregate
    with SUM() GROUP BY date, so lump-sum is equivalent for rolled-up metrics.
#}
{% macro chainlink_fm_rewards_daily(chain) %}
with
    fm_reward_evt_transfer as (
        select
            to_address as admin_address
            , MAX(operator_name) as operator_name
            , MAX(reward_evt_transfer.block_timestamp) as evt_block_time
            , MAX(amount) as token_value
        from
        {% if chain == "arbitrum" %}
            {{ source('ARBITRUM_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "avalanche" %}
            {{ source('AVALANCHE_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "bsc" %}
            {{ source('BSC_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "ethereum" %}
            {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "gnosis" %}
            {{ source('GNOSIS_FLIPSIDE_OSS', 'ez_token_transfers') }}
        {% elif chain == "optimism" %}
            {{ source('OPTIMISM_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "polygon" %}
            {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
        {% endif %} reward_evt_transfer
            inner join {{ ref('dim_chainlink_'~chain~'_price_feeds_oracle_addresses') }} price_feeds ON lower(price_feeds.aggregator_address) = lower(reward_evt_transfer.from_address)
            left join {{ ref('dim_chainlink_'~chain~'_ocr_operator_admin_meta') }} fm_operator_admin_meta ON lower(fm_operator_admin_meta.admin_address) = lower(reward_evt_transfer.to_address)
        {% if is_incremental() %}
            where reward_evt_transfer.block_timestamp >= (select dateadd('day', -3, max(date_start)) from {{ this }})
        {% endif %}
        group by
            tx_hash
            , event_index
            , to_address
    )
    , fm_reward_evt_transfer_daily as (
        select
            evt_block_time::date as date_start
            , MAX(cast(date_trunc('month', evt_block_time) as date)) as date_month
            , fm_reward_evt_transfer.admin_address as admin_address
            , MAX(fm_reward_evt_transfer.operator_name) as operator_name
            , SUM(token_value) as token_amount
        from fm_reward_evt_transfer
        group by date_start, admin_address
    )
    , link_usd_daily as ({{get_coingecko_price_with_latest("chainlink")}})
select
    '{{chain}}' as chain
    , t.date_start
    , t.date_month
    , t.admin_address
    , t.operator_name
    , t.token_amount
    , coalesce(t.token_amount * p.price, 0) as usd_amount
from fm_reward_evt_transfer_daily t
left join link_usd_daily p on t.date_start = p.date
order by 2, 4

{% endmacro %}
