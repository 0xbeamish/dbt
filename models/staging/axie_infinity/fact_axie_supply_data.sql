{{
    config(
        materialized="table",
        snowflake_warehouse="AXIE",
    )
}}

with base as (
    SELECT
        block_timestamp::date as date,
        sum(amount_raw/pow(10,18)) as amount_native
    FROM {{ ref('fact_ethereum_token_transfers') }} t
    WHERE TRUE
        AND lower(from_address) = lower('0x65919FB2FEa8A131129BAdec56e126EcC1beA979') -- Token Vesting Contract
        AND t.contract_address = lower('0xF5D669627376EBd411E34b98F19C868c8ABA5ADA') -- Old AXS Contract address
    GROUP BY 1
)
, staking_contract as (
   SELECT
        block_timestamp::date as date,
        SUM(CASE WHEN lower(from_address) = lower('0x05b0bb3c1c320b280501b86706c3551995bc8571')
            THEN -amount_native
            ELSE amount_native
            END) AS net_staking_flow
    FROM {{ ref('fact_ronin_token_transfers') }} t
    WHERE TRUE
        AND ( lower(from_address) = lower('0x05b0bb3c1c320b280501b86706c3551995bc8571') -- Staking Contract
        OR lower(to_address) = lower('0x05b0bb3c1c320b280501b86706c3551995bc8571'))
        AND t.contract_address = lower('0x97a9107c1793bc407d6f527b77e7fff4d812bece') -- Old AXS Contract address
    GROUP BY 1
)
, date_spine as (
    SELECT
        date
    FROM {{ ref('dim_date_spine') }}
    WHERE date between (SELECT min(date) FROM base) and to_date(sysdate())
)
, treasury_balance as (
    SELECT * FROM {{ ref('fact_axie_treasury_balance') }}
    WHERE contract_address = lower('0x97a9107c1793bc407d6f527b77e7fff4d812bece')
)
SELECT
    ds.date
    , amount_native as daily_emission
    , SUM(amount_native) OVER (ORDER BY ds.date ASC) as cumulative_emissions
    , net_staking_flow
    , SUM(net_staking_flow) OVER (ORDER BY ds.date ASC) as cumulative_staked
    , t.daily_balance_native as treasury_balance_native
    , t.daily_balance as treasury_balance
    , 270000000 as total_supply_native
    , 59985000 as initial_supply
    , initial_supply + coalesce(cumulative_emissions,0) - coalesce(t.daily_balance_native,0) - coalesce(cumulative_staked, 0) as outstanding_supply_native
    , outstanding_supply_native as circulating_supply_native
FROM
    date_spine ds
LEFT JOIN base b ON ds.date = b.date
LEFT JOIN staking_contract s ON s.date = ds.date
LEFT JOIN treasury_balance t on t.date = ds.date

