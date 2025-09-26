{% macro stablecoin_fees(chain) %}
with transactions as (
    select
        t1.block_timestamp::date as date
        , gas_usd
        , tx_fee
    from {{ ref("fact_" ~ chain ~ "_transactions_v2") }} t1
    {% if chain == "tron" %}
    inner join {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }} t2 on ('0x' || t2.tx_hash) = t1.tx_hash
    {% else %}
    inner join {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }} using(tx_hash)
    {% endif %}
    {% if is_incremental() %}
        where t1.block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
 select 
    date
    , sum(gas_usd) as stablecoin_fees
    , sum(tx_fee) as stablecoin_fees_native
    
    , avg(gas_usd) as avg_stablecoin_fees
    , avg(tx_fee) as avg_stablecoin_fees_native

    , median(gas_usd) as median_stablecoin_fees
    , median(tx_fee) as median_stablecoin_fees_native   
from transactions
group by date
order by date desc
{% endmacro %}