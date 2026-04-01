{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
        database="EDGEX",
        schema="core",
        alias="ez_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}


WITH trading_data AS (
    SELECT 
        date,
        symbol as token,
        SUM(trades) AS txns,
        SUM(volume) AS volume,
        ROW_NUMBER() OVER (PARTITION BY date ORDER BY SUM(volume) DESC) AS rnk
    FROM {{ ref('fact_edgex_trading_data') }}
    GROUP BY 1, 2
)
, open_interest AS (
    SELECT 
        date,
        symbol as token,
        SUM(open_interest) AS open_interest
    FROM {{ ref('fact_edgex_oi') }}
    GROUP BY 1, 2
)
, combined_data as (
    SELECT
        td.date,
        td.token,
        SUM(td.txns) AS perp_txns,
        SUM(td.volume) AS perp_volume,
        SUM(oi.open_interest) AS open_interest
    FROM trading_data td
    left join open_interest oi using (date, token)
    GROUP BY 1, 2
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
            when sym in ('ETH','BTC','SOL') then sym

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
        , sum(perp_txns) as perp_txns
        , sum(perp_volume) as perp_volume
        , sum(open_interest) as open_interest
    from combined_data
    left join token_groups using (token)
    group by date, token_type
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['combined_data_by_token_group'], column_name='token_type') }}
)

select
    date_spine.date
    , date_spine.token_type
    , combined_data_by_token_group.perp_txns
    , combined_data_by_token_group.perp_volume
    , combined_data_by_token_group.open_interest
from date_spine
left join combined_data_by_token_group using (date, token_type)
