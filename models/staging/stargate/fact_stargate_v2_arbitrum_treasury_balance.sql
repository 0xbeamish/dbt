{{
    config(
        materialized="incremental",
        unique_key=["unique_id", "protocol"],
        incremental_strategy="merge",
        snowflake_warehouse="MEDIUM",
    )
}}

with
treasury_data as (
    {{ forward_filled_address_balances(
        artemis_application_id="stargate",
        type="treasury",
        chain="arbitrum"
    )}}
)

, treasury_balances as (
    select
        date
        , case
            when substr(t1.symbol, 0, 2) = 'S*' then 'stargate'
            else 'wallet'
        end as protocol
        , address
        , treasury_data.contract_address
        , upper(replace(t1.symbol, 'S*', '')) as symbol
        , balance_native
        , balance
        , balance_raw
        , unique_id
    from treasury_data
    inner join {{ ref("dim_coingecko_token_map") }} t1
        on lower(t1.contract_address) = lower(treasury_data.contract_address) and t1.chain = 'arbitrum'
)

select
    date
    , protocol
    , 'arbitrum' as chain
    , contract_address
    , symbol
    , address
    , balance_raw
    , balance_native
    , balance
    , unique_id
from treasury_balances
