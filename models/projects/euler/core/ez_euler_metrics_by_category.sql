{{
    config(
        snowflake_warehouse="EULER",
        materialized="table",
        database="EULER",
        schema="core",
        tags=["ez_metrics"],
        alias="ez_metrics_by_category"
    )
}}

with base as (
    select
        date,
        vault_address,
        vault_name,
        lending_loan_capacity,
        lending_loans,
        lending_deposits,
        tvl,
        lending_fees,
        lending_interest_fees,
        borrow_apy,
        supply_apy,
        borrow_apy_7d,
        supply_apy_7d,
        borrow_apy_30d,
        supply_apy_30d
    from {{ ref("ez_euler_metrics_by_pool") }}
)

, norm as (
    select
        b.*,
        -- Normalize: lower-case, replace non [a-z0-9] with space, squeeze spaces
        trim(regexp_replace(lower(vault_name), '[^a-z0-9]+', ' ')) as name_norm
    from base b
)
, tokens as (
    -- Tokenize into one row per token
    select
        n.*,
        f.value::string as token
    from norm n,
    lateral flatten(input => split(name_norm, ' ')) f
)

, flags as (
    select
        date
        , vault_address
        /* LP / index-like pool tokens */
        , max(case when token in ('lp','rlp','hlp','hwhlp','pool','escrow','vault','curve')
                  or token like '%escrow%'
                then 1 else 0 end)
            as is_lp
        /* Pendle PT */
        , max(case when token = 'pt' then 1 else 0 end) 
            as is_pt
        /* BTC & wrapped */
        , max(case when token in ('btc','wbtc','ebtc','tbtc','lbtc','cbbtc','ibtc','unibtc','strbtc','wstrbtc','pumpbtc')
                  or token like '%btc%'
              then 1 else 0 end) 
            as is_btc
        /* ETH & LST/LRT */
        , max(case when token in (
                    'eth','weth','reth','steth','wsteth','weeth','weeths','weethk','ethx','cbeth','ezeth','zeth',
                    'rseth','pufeth','ageth','apxeth','miweeths','inwsteths','rsteth','woeth','eth'
                  )
                  or token like '%eth%'
              then 1 else 0 end) 
            as is_eth
        /* RWA / Bills / Treasuries */
        , max(case when token in ('tbill','thbill','mtbill','lvlusd','slvlusd','usd29y','jr','sr')
                  or token like 'jr%usde' or token like 'sr%usde'
              then 1 else 0 end) 
            as is_rwa

        /* Gold / commodities */
        , max(case when token in ('xaut','paxg','xau') then 1 else 0 end) 
            as is_gold

        /* Non-USD Fiat / FX */
        , max(case when token in ('eurc','tryb','jpyc') then 1 else 0 end) 
            as is_fx

        /* Stablecoins (USD) — generous: handles xusd, susde, usd0, usdai, etc. */
        , max(case when token in (
                    'usdc','usdt','dai','usde','eusd','pyusd','fdusd','gho','crvusd','frax','tusd','usds','usr','rlusd',
                    'usdl','usdy','usdtb','usyc','usn','usd0','usdai','usdf','usdaf','yusd','rusd','cusd','susd','usdp',
                    'usd3','bold','usd29y','usdTB','usdy'
                    )
                    or token like 'xusd%'    
                    or token like 's%usd%'   
                    or token like 'c%usd%'   
                    or token like 'usd%'     
                    or token like '%usd'     
                    or token like '%usde%'   
                    or token like '%usds%'   
              then 1 else 0 end) 
            as is_stable
    from tokens
    group by 1,2
)

, labeled as (
    select
        n.date
        , n.vault_address
        , n.vault_name
        , n.lending_loan_capacity
        , n.lending_loans
        , n.lending_deposits
        , n.tvl
        , n.lending_fees
        , n.lending_interest_fees
        , n.borrow_apy
        , n.supply_apy
        , n.borrow_apy_7d
        , n.supply_apy_7d
        , n.borrow_apy_30d
        , n.supply_apy_30d
        , case
            when f.is_lp = 1 then 'LP Tokens'
            when f.is_pt = 1 then 'Pendle PT'
            when f.is_btc = 1 then 'BTC & wrapped BTC'
            when f.is_eth = 1 then 'ETH & LST/LRT'
            when f.is_rwa = 1 then 'RWA Dollar/Bills'
            when f.is_gold = 1 then 'Gold/Commodity'
            when f.is_fx = 1 then 'Non-USD Fiat/FX'
            when f.is_stable = 1 then 'Stablecoin (USD)'
            else 'Other'
        end as token_category
    from norm n
    left join flags f using (date, vault_address)
)
, date_spine as (
    SELECT
        date
        , token_category
    from {{ ref("dim_date_spine") }}
    cross join (select distinct token_category from labeled)
    where date between (select min(date) from labeled) and to_date(sysdate())
)

select
    date_spine.date
    , date_spine.token_category as category

    -- Aggregates
    , sum(tvl) as tvl
    , sum(lending_deposits) as lending_deposits
    , sum(lending_loans) as lending_loans
    , sum(lending_loan_capacity) as lending_loan_capacity
    , sum(lending_fees) as lending_fees
    , sum(lending_interest_fees) as lending_interest_fees

    -- Bespoke Data
    , sum(lending_loans) / nullif(sum(lending_loan_capacity), 0) as utilization_ratio
    , avg(borrow_apy) as borrow_apy
    , avg(supply_apy) as supply_apy
    , avg(borrow_apy_7d) as borrow_apy_7d
    , avg(supply_apy_7d) as supply_apy_7d
    , avg(borrow_apy_30d) as borrow_apy_30d
    , avg(supply_apy_30d) as supply_apy_30d
    , sum(borrow_apy * tvl) / nullif(sum(tvl), 0) as borrow_apy_tvl_weighted
    , sum(supply_apy * tvl) / nullif(sum(tvl), 0) as supply_apy_tvl_weighted
    , sum(borrow_apy_7d * tvl) / nullif(sum(tvl), 0) as borrow_apy_7d_tvl_weighted
    , sum(supply_apy_7d * tvl) / nullif(sum(tvl), 0) as supply_apy_7d_tvl_weighted
    , sum(borrow_apy_30d * tvl) / nullif(sum(tvl), 0) as borrow_apy_30d_tvl_weighted
    , sum(supply_apy_30d * tvl) / nullif(sum(tvl), 0) as supply_apy_30d_tvl_weighted

from date_spine
left join labeled using (date, token_category)
group by 1, 2
order by date, token_category