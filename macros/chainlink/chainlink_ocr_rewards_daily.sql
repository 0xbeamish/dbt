{% macro chainlink_ocr_rewards_daily(chain) %}
with
    ocr_reward_evt_transfer as (
        select
            reward_evt_transfer.to_address as admin_address
            , max(operator_name) as operator_name
            , max(reward_evt_transfer.block_timestamp) as evt_block_time
            , max(reward_evt_transfer.amount) as token_value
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
        inner join {{ ref('fact_chainlink_'~chain~'_ocr_reward_transmission_logs') }} ocr_reward_transmission_logs
            on lower(ocr_reward_transmission_logs.contract_address) = lower(reward_evt_transfer.from_address)
        left join {{ ref('dim_chainlink_'~chain~'_ocr_operator_admin_meta') }} ocr_operator_admin_meta
            on lower(ocr_operator_admin_meta.admin_address) = lower(reward_evt_transfer.to_address)
        where reward_evt_transfer.block_timestamp >= (
            {% if is_incremental() %}
                select dateadd('day', -7, max(date_start)) from {{ this }}
            {% else %}
                select min(block_timestamp) from {{ ref('fact_chainlink_'~chain~'_ocr_reward_transmission_logs') }}
            {% endif %}
        )
        group by
            reward_evt_transfer.tx_hash
            , reward_evt_transfer.event_index
            , reward_evt_transfer.to_address
    )
    , ocr_reward_evt_transfer_daily as (
        select
            evt_block_time::date as date_start
            , max(cast(date_trunc('month', evt_block_time) as date)) as date_month
            , admin_address
            , max(operator_name) as operator_name
            , sum(token_value) as token_amount
        from ocr_reward_evt_transfer
        group by date_start, admin_address
    )
    , link_usd_daily as ({{ get_coingecko_price_with_latest("chainlink") }})
    , ocr_reward_daily as (
        select
            ord.date_start
            , ord.date_month
            , ord.admin_address
            , ord.operator_name
            {% if chain == 'polygon' %}
                , ord.token_amount + coalesce(reconcile_daily.token_amount, 0) as token_amount
                , coalesce((ord.token_amount + coalesce(reconcile_daily.token_amount, 0)) * lud.price, 0) as usd_amount
            {% else %}
                , ord.token_amount
                , coalesce(ord.token_amount * lud.price, 0) as usd_amount
            {% endif %}
        from ocr_reward_evt_transfer_daily ord
        left join link_usd_daily lud
            on ord.date_start = lud.date
        {% if chain == 'polygon' %}
        left join {{ ref('fact_chainlink_polygon_ocr_reconcile_daily') }} reconcile_daily
            on reconcile_daily.date_start = ord.date_start
            and reconcile_daily.admin_address = ord.admin_address
        {% endif %}
    )
select
    '{{ chain }}' as chain
    , date_start
    , date_month
    , admin_address
    , operator_name
    , token_amount
    , usd_amount
from ocr_reward_daily
{% endmacro %}
