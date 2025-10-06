{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="ANALYTICS_XL",
        unique_key=["date", "currency_pair_name"],
    )
}}

select 
    run_date as date
    , open
    , high
    , low
    , close
    , currency_pair_name
    , split_part(currency_pair_name, '/', 1) as base
    , split_part(currency_pair_name, '/', 2) as quote
from forex_openmetadata.stock.forex_metrics
where currency_pair_name not in ('JPY/USD', 'NGN/USD')
{% if is_incremental() %}
    and run_date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
union all
--There is an issue with JPY/USD in the forex_metrics table
select 
    run_date as date
    , 1/open as open
    , 1/high as high
    , 1/low as low
    , 1/close as close
    , split_part(currency_pair_name, '/', 2) || '/' || split_part(currency_pair_name, '/', 1) as currency_pair_name
    , split_part(currency_pair_name, '/', 2) as base
    , split_part(currency_pair_name, '/', 1) as quote
from forex_openmetadata.stock.forex_metrics
where (
        (quote = 'USD' and  base = 'JPY')
        or (quote = 'USD' and base = 'NGN')
    )
{% if is_incremental() %}
    and run_date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}

