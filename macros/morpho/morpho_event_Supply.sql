{% macro morpho_event_Supply(chain, morpho_blue_contract, protocol_name) %}

select
    {% if chain == 'polygon' %} distinct {% endif %}    -- DISTINCT is required for polygon due to duplicates in source table
    e.block_timestamp
    , e.transaction_hash
    , e.event_index
    , (TRY_TO_DOUBLE(DECODED_LOG:assets::string) / POW(10,COALESCE( d.decimals,18))) AS assets
    , DECODED_LOG:caller::string AS caller
    , DECODED_LOG:id::string AS market_id
    , DECODED_LOG:onBehalf::string AS on_behalf
    , (TRY_TO_DOUBLE(DECODED_LOG:shares::string) / 1E18) AS shares
from {{ ref("fact_" ~ chain ~ "_decoded_events") }} e
left join {{ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_CreateMarket')}} m on lower(m.market_id) = lower(e.DECODED_LOG:id::string)
left join {{ref('dim_coingecko_token_map')}} d on lower(m.loan_token) = lower(d.contract_address)
where lower(e.contract_address) = lower('{{ morpho_blue_contract }}')
and event_name = 'Supply'
and d.chain='{{ chain }}'
{% if chain == 'base' %}
    and DECODED_LOG:caller::string <> lower('0xda1c2c3c8fad503662e41e324fc644dc2c5e0ccd') -- Contract with function "InflateMorphoMetrics" https://basescan.org/address/0xda1c2c3c8fad503662e41e324fc644dc2c5e0ccd
{% endif %}
{% if is_incremental() %}
    and e.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
{% endmacro %}
