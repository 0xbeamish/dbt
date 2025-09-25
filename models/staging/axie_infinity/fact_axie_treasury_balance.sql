{{
    config(
        materialized="table",
        snowflake_warehouse="AXIE",
    )
}}

with date_bounds as (
    SELECT
        min(block_timestamp::date) as min_date,
        current_date as max_date
    FROM {{ ref("fact_ronin_token_transfers") }}
    WHERE (to_address in ('0x245db945c485b68fdc429e4f7085a1761aa4d45d', '0xa99cacd1427f493a95b585a5c7989a08c86a616b')
           OR from_address in ('0x245db945c485b68fdc429e4f7085a1761aa4d45d', '0xa99cacd1427f493a95b585a5c7989a08c86a616b'))
    AND amount_native is not null
),

date_spine as (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= (SELECT min_date FROM date_bounds)
    AND date <= (SELECT max_date FROM date_bounds)
),

-- Single scan of transfers table to calculate net flows
daily_flows as (
    SELECT
        block_timestamp::date as date,
        contract_address,
        -- Net flow for new treasury address
        sum(case when to_address in ('0x245db945c485b68fdc429e4f7085a1761aa4d45d', '0xa99cacd1427f493a95b585a5c7989a08c86a616b') then amount_native 
        when from_address in ('0x245db945c485b68fdc429e4f7085a1761aa4d45d', '0xa99cacd1427f493a95b585a5c7989a08c86a616b') then -amount_native
        else 0 end) as net_flow
    FROM {{ ref("fact_ronin_token_transfers") }}
    WHERE
        (to_address in ('0x245db945c485b68fdc429e4f7085a1761aa4d45d', '0xa99cacd1427f493a95b585a5c7989a08c86a616b')
        OR from_address in ('0x245db945c485b68fdc429e4f7085a1761aa4d45d', '0xa99cacd1427f493a95b585a5c7989a08c86a616b'))
        AND (from_address <> '0xa99cacd1427f493a95b585a5c7989a08c86a616b' and to_address <> '0x245db945c485b68fdc429e4f7085a1761aa4d45d')
        AND amount_native is not null
    GROUP BY 1, 2
),

-- Create complete date x address combinations for forward filling
address_spine as (
    SELECT 
        distinct ds.date,
        addr.contract_address
    FROM date_spine ds
    CROSS JOIN (SELECT contract_address FROM daily_flows) as addr(contract_address)
),

-- Join with flows and forward fill
flows_with_spine as (
    SELECT
        asp.date,
        asp.contract_address,
        coalesce(fu.net_flow, 0) as daily_net_flow
    FROM address_spine asp
    LEFT JOIN daily_flows fu
        ON asp.date = fu.date
        AND asp.contract_address = fu.contract_address
),

-- Calculate running balance
running_balances as (
    SELECT
        date,
        contract_address,
        daily_net_flow,
        sum(daily_net_flow) OVER (
            PARTITION BY contract_address 
            ORDER BY date 
            ROWS UNBOUNDED PRECEDING
        ) as daily_balance_native
    FROM flows_with_spine
)
, prices as (
    {{ get_multiple_coingecko_price_with_latest("ronin") }}
)

SELECT
    rb.date,
    rb.contract_address,
    rb.daily_net_flow,
    rb.daily_balance_native,
    p.price,
    rb.daily_balance_native * p.price as daily_balance
FROM running_balances rb
left join prices p
    on rb.date = p.date
    and lower(rb.contract_address) = lower(p.contract_address)
ORDER BY rb.contract_address, rb.date
