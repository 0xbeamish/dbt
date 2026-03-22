{% macro morpho_event_WithdrawCollateral(chain, morpho_blue_contract, protocol_name) %}

{% set no_pendle_chains = ['katana', 'polygon', 'unichain', 'worldchain', 'plume', 'monad'] %}

{% if chain not in no_pendle_chains %}
WITH pendle_assets AS (
    SELECT
        DISTINCT
        chain,
        pt_address,
        sy_address,
        yield_token
    FROM
        {{ref('fact_pendle_sy_info')}}
    LEFT JOIN {{ref('dim_pendle_' ~ chain ~ '_market_metadata')}} USING(sy_address)
    WHERE yield_token is not null
)
{% endif %}
SELECT
    {% if chain == 'polygon' %} distinct {% endif %} -- DISTINCT is required for polygon due to duplicates in source table
    e.block_timestamp
    , e.transaction_hash
    , e.event_index
    , (TRY_TO_DOUBLE(DECODED_LOG:assets::string) / POW(10,COALESCE( d.decimals,18))) AS assets
    , DECODED_LOG:caller::string AS caller
    , DECODED_LOG:id::string AS market_id
    , DECODED_LOG:onBehalf::string AS on_behalf
    , DECODED_LOG:receiver::string AS receiver
FROM {{ ref("fact_" ~ chain ~ "_decoded_events") }} e
LEFT JOIN {{ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_CreateMarket')}} m ON lower(m.market_id) = lower(e.DECODED_LOG:id::string)
LEFT JOIN {{ref('dim_coingecko_token_map')}} d ON lower(m.collateral_token) = lower(d.contract_address) and d.chain = '{{ chain }}'
{% if chain not in no_pendle_chains %}
LEFT JOIN pendle_assets p ON pt_address = collateral_token AND p.chain = '{{ chain }}'
LEFT JOIN {{ref('dim_coingecko_token_map')}} d2 ON lower(p.yield_token) = lower(d2.contract_address) and d2.chain = '{{ chain }}'
{% endif %}
WHERE lower(e.contract_address) = lower('{{ morpho_blue_contract }}')
AND event_name = 'WithdrawCollateral'
{% if is_incremental() %}
    AND e.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
{% endmacro %}
