{{
    config(
        materialized="table",
        snowflake_warehouse="THESANDBOX",
    )
}}

with foundation_balance_native as (
    select
        date
        , sum(
            case when lower(address) = lower('0x8FFA64FB50559c3Ff09a1022b84B2c5233ed8068') then balance_native else 0 end
        ) foundation_balance_native
    from {{ ref("fact_thesandbox_treasury_insider_addresses") }}
    where lower(contract_address) = lower('0x3845badade8e6dff049820680d1f14bd3903a5d0')
    group by 1
)
, vesting_schedule AS (
-- Based on https://web.archive.org/web/20250320142248/https://www.htx.com/support/900002581306/
  SELECT 
    DATEADD('month', months, '2020-08-14'::DATE) as vesting_date,
    tokens
  FROM (
    VALUES 
    -- Seed/Strategic: 635,277,777 total, 3yr vesting, 12mo cliff, 20% every 6mo
    (12, 635277777 * 0.2),
    (18, 635277777 * 0.2),
    (24, 635277777 * 0.2),
    (30, 635277777 * 0.2),
    (36, 635277777 * 0.2),
    -- Founders/Team/Advisors: 870,000,000 total, 5yr vesting, 12mo cliff, 12.5% every 6mo
    (12, 870000000 * 0.125),
    (18, 870000000 * 0.125),
    (24, 870000000 * 0.125),
    (30, 870000000 * 0.125),
    (36, 870000000 * 0.125),
    (42, 870000000 * 0.125),
    (48, 870000000 * 0.125),
    (54, 870000000 * 0.125),
    (60, 870000000 * 0.125)
  ) t(months, tokens)
)
, cleaned_vesting_schedule as (
    SELECT 
        vesting_date as date,
        ROUND(SUM(tokens), 0) as vested_supply,
    FROM vesting_schedule
    GROUP BY vesting_date
    ORDER BY vesting_date
)
select
    date

    , 360000000 as launchpad_sale -- For illustrative purposes but not actually used explicitly in calculations
    , 774722223 as company_reserve -- For illustrative purposes but not actually used explicitly in calculations

    , 3000000000 as total_supply -- Total supply of SAND
    , 635277777 + 870000000 as total_insider_allocation -- Total insider allocation including seed/strategic and founders/team/advisors
    , sum(vested_supply) over (order by fbn.date) as cumulative_vested_supply
    , coalesce(total_insider_allocation,0) - coalesce(cumulative_vested_supply,0) as unvested_insider_allocation
    , total_supply - foundation_balance_native as outstanding_supply_native
    , outstanding_supply_native - unvested_insider_allocation as circulating_supply_native
from foundation_balance_native fbn
left join cleaned_vesting_schedule vs using (date)
WHERE fbn.date >= '2020-08-16'