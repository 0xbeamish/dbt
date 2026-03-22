{% macro morpho_event_AccrueInterest(chain, morpho_blue_contract, protocol_name) %}
select
    {% if chain == 'polygon' %} distinct {% endif %} -- DISTINCT is required for polygon due to duplicates in source table
    e.block_timestamp
    , e.transaction_hash
    , e.event_index
    , DECODED_LOG:id::string AS market_id
    , (TRY_TO_DOUBLE(DECODED_LOG:feeShares::string) / 1E18) AS fee_shares
    , (TRY_TO_DOUBLE(DECODED_LOG:interest::string) / POW(10,COALESCE( d.decimals,18))) AS interest
    , (TRY_TO_DOUBLE(DECODED_LOG:prevBorrowRate::string) / 1E18) AS prev_borrow_rate
from {{ ref("fact_" ~ chain ~ "_decoded_events") }} e
left join {{ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_CreateMarket')}} m on lower(m.market_id) = lower(e.DECODED_LOG:id::string)
left join {{ref('dim_coingecko_token_map')}} d on lower(m.loan_token) = lower(d.contract_address)
where lower(e.contract_address) = lower('{{ morpho_blue_contract }}')
and event_name = 'AccrueInterest'
and d.chain='{{ chain }}'
AND e.transaction_hash <> '0x4da76b07976982ab2bfda9ca2147aea518d2d4c76e7503b0c341761029d8abe5' -- bad transaction on Plume
{% if is_incremental() %}
    and e.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
{% endmacro %}
