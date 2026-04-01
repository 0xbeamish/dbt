{{
    config(
        materialized='table',
        snowflake_warehouse='LIGHTER',
        database='LIGHTER',
        schema='core',
        alias='ez_metrics_by_token_type',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with oi_data as (
  select 
    cast(date as date) as date,
    upper(symbol) as symbol,
    MAX(oi_notional_value) as oi_notional_value
  from {{ ref('fact_lighter_oi_data') }}
  where date >= '2025-09-08'
  group by 1, 2
),
lighter_stats as (
  select 
    cast(date as date) as date,
    upper(symbol) as symbol,
    trade_count,
    volume
  from {{ ref('fact_lighter_daily_stats') }}
),
volume_data as (
  select 
    cast(date as date) as date,
    upper(symbol) as symbol,
    perp_volume as volume
  from {{ ref('fact_lighter_volume') }}
),
date_spine as (
  select date
  from {{ ref('dim_date_spine') }}
  where date between date '2025-01-17' and (to_date(sysdate()) - 1)
),
tokens as (
  select distinct symbol from oi_data
  union
  select distinct symbol from lighter_stats
  union
  select distinct symbol from volume_data
),
token_date_spine as (
  select d.date, t.symbol
  from date_spine d
  cross join tokens t
)
, combined_data as (
    select
        tds.date,
        tds.symbol as token,
        MAX(o.oi_notional_value) * 2 as open_interest,
        MAX(s.trade_count) as perp_txns,
        MAX(v.volume) as perp_volume
    from token_date_spine tds
    left join oi_data o
        on o.date = tds.date and o.symbol = tds.symbol
    left join lighter_stats s
        on s.date = tds.date and s.symbol = tds.symbol
    left join volume_data v
        on v.date = tds.date and v.symbol = tds.symbol
    group by 1, 2
)
, token_groups as (
    with base as (
        select distinct token
        from combined_data
    )
    , norm as (
        select
            token
            , case
                when position(':' in upper(token)) > 0 then split_part(upper(token), ':', 1)
                else null
            end as namespace_u
            , case
                when position(':' in upper(token)) > 0 then split_part(upper(token), ':', 2)
                else upper(token)
            end as sym_raw
            , case
                when position(':' in upper(token)) > 0
                    then trim(split_part(upper(token), ':', 2))
                else regexp_replace(upper(token), '[0-9]+$', '')
            end as sym_no_suffix
        from base
    )
    , final as (
        select
            token
            , namespace_u
            , case
                when sym_no_suffix in (
                    'UBTC','UETH','USOL','UAVAX','UBNB','UATOM','UDOGE','UBONK','UMON','UPUMP','UXPL','UFART','UENA'
                )
                    then substr(sym_no_suffix, 2)
                else sym_no_suffix
            end as sym
        from norm
    )
    select
        token
        , case
            /* ===== Majors ===== */
            when sym in ('ETH','BTC','SOL','LIT') then sym

            /* ===== Commodities ===== */
            when (namespace_u in ('FLX','XYZ') and sym in ('GOLD','SILVER','OIL','WTI','BRENT'))
              or sym in ('PAXG','XAUT','GOLD','SILVER')
            then 'Commodities'

            /* ===== Forex ===== */
            when sym in ('USD','EUR','JPY','GBP','AUD','CAD','CHF','CNY','HKD','SGD')
              or regexp_like(sym, '^(USD|EUR|JPY|GBP|AUD|CAD|CHF|CNY|HKD|SGD)[A-Z]{3}$')
            then 'Forex'

            /* ===== Equities ===== */
            when namespace_u in ('XYZ','VNTL','FLX') then 'Equities'

            /* ===== Stablecoins ===== */
            when sym in (
                'USDC','USDT','DAI','TUSD','FDUSD','PYUSD','GUSD','LUSD','FRAX',
                'USDE','USDH','USDHL','USR','USUAL','USDXL','USH'
            )
              or regexp_like(sym, '^USD[A-Z0-9]{0,4}$')
            then 'Stablecoins'

            /* ===== Privacy Coins ===== */
            when sym in ('XMR','ZEC','SCR','FIRO','ZEN','ROSE') then 'Privacy Coin'

            /* ===== Oracle ===== */
            when sym in ('LINK','PYTH','TRB','UMA') then 'Oracle'

            /* ===== Bridge ===== */
            when sym in ('STG','AXL','OMNIX','BRIDGE','WORMHOLE') then 'Bridge'

            /* ===== DePIN ===== */
            when sym in ('FIL','AR','AKT','IO','GRASS','HEMI','HNT') then 'DePIN'

            /* ===== Gaming ===== */
            when sym in ('IMX','GALA','YGG','BIGTIME','PIXEL','ILV','NFT') then 'Gaming'

            /* ===== RWA ===== */
            when sym in ('ONDO','PROVE','THBILL','PAXG','XAUT') then 'RWA'

            /* ===== L1s ===== */
            when sym in (
                'BNB','AVAX','NEAR','SUI','SEI','APT','ATOM','DOT','TON','ADA',
                'TRX','ICP','LTC','BCH','XLM','STX','MINA','CFX','BERA'
            ) then 'L1'

            /* ===== L2s ===== */
            when sym in ('OP','ARB','STRK','ZK','BLAST','LINEA','BASE','MNT')
            then 'L2'

            /* ===== DeFi ===== */
            when sym in (
                'AAVE','UNI','COMP','MKR','CRV','SNX','PENDLE','MORPHO',
                'LDO','RUNE','GMX','SUSHI','BAL','ENA'
            ) then 'Lending/Borrowing'

            /* ===== Memecoins ===== */
            when sym in (
                'DOGE','FARTCOIN','kPEPE','kSHIB','kBONK','CHILLGUY','WIF','kFLOKI','kDOGS','PURR',
                'TRUMP','MELANIA','PENGU','GOAT','VINE','BOME','HMSTR','GRIFFAIN','ANIME',
                'POPCAT','MEME','MEW','TURBO'
            ) then 'Memecoins'

            else 'Others'
        end as token_grouped
    from final
)
, combined_data_by_token_group as (
    select
        date
        , coalesce(token_grouped, 'Others') as token_type
        , sum(coalesce(open_interest, 0)) as open_interest
        , sum(coalesce(perp_txns, 0)) as perp_txns
        , sum(coalesce(perp_volume, 0)) as perp_volume
    from combined_data
    left join token_groups using (token)
    where open_interest is not null 
       or perp_txns is not null 
       or perp_volume is not null
    group by date, token_type
)

select
    date
    , token_type
    , open_interest
    , perp_txns
    , perp_volume
from combined_data_by_token_group
where open_interest > 0 
   or perp_txns > 0 
   or perp_volume > 0
order by date, token_type

