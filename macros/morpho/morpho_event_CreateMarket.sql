{% macro morpho_event_CreateMarket(chain, morpho_blue_contract) %}
select
    {% if chain == 'polygon' %} distinct {% endif %} -- polygon-only defensive distinct; see #4061
    e.block_timestamp
    , e.transaction_hash
    , e.event_index
    , DECODED_LOG:id::string AS market_id
    , DECODED_LOG:marketParams:collateralToken::string AS collateral_token
    , DECODED_LOG:marketParams:loanToken::string AS loan_token
    , DECODED_LOG:marketParams:oracle::string AS oracle_address
    , DECODED_LOG:marketParams:irm::string AS irm_address
    , TRY_TO_NUMBER(DECODED_LOG:marketParams:lltv::string) AS lltv_raw
    , (TRY_TO_DOUBLE(DECODED_LOG:marketParams:lltv::string) / POW(10, 18)) AS lltv_percentage
from {{ ref("fact_" ~ chain ~ "_decoded_events") }} e
where lower(e.contract_address) = lower('{{ morpho_blue_contract }}')
and event_name = 'CreateMarket'
{% if is_incremental() %}
    and e.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
qualify row_number() over (partition by e.transaction_hash, e.event_index order by e.block_timestamp desc) = 1
{% endmacro %}
