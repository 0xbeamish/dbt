{% macro morpho_event_Liquidate(chain, morpho_blue_contract, protocol_name) %}
select
    {% if chain == 'polygon' %} distinct {% endif %} -- DISTINCT is required for polygon due to duplicates in source table
    e.block_timestamp
    , e.transaction_hash
    , e.event_index
    , DECODED_LOG:id::string AS market_id
    , (TRY_TO_DOUBLE(DECODED_LOG:badDebtAssets::string) / POW(10,COALESCE( d.decimals,18))) AS bad_debt_assets_amount
    , (TRY_TO_DOUBLE(DECODED_LOG:badDebtShares::string) / 1E18) AS bad_debt_shares
    , DECODED_LOG:borrower::string AS borrower
    , DECODED_LOG:caller::string AS caller
    , (TRY_TO_DOUBLE(DECODED_LOG:repaidAssets::string) / POW(10,COALESCE( d.decimals,18))) AS repaid_assets_amount
    , (TRY_TO_DOUBLE(DECODED_LOG:repaidShares::string) / 1E18) AS repaid_shares
    , (TRY_TO_DOUBLE(DECODED_LOG:seizedAssets::string) / POW(10,COALESCE( d2.decimals,18))) AS seized_assets_amount

from {{ ref("fact_" ~ chain ~ "_decoded_events") }} e
left join {{ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_event_CreateMarket')}} m on lower(m.market_id) = lower(e.DECODED_LOG:id::string)
left join {{ref('dim_coingecko_token_map')}} d on lower(m.loan_token) = lower(d.contract_address)
left join {{ref('dim_coingecko_token_map')}} d2 on lower(m.collateral_token) = lower(d2.contract_address)
where lower(e.contract_address) = lower('{{ morpho_blue_contract }}')
and event_name = 'Liquidate'
and d.chain='{{ chain }}'
and d2.chain='{{ chain }}'
{% if is_incremental() %}
    and e.block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
{% endmacro %}
