{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with 
    distinct_tokens as (
        select distinct base_asset as token_raw
        from {{ ref('fact_hyperliquid_trades') }}
    )
    , distinct_tokens_canonical as (
        select distinct
            case
                when upper(token_raw) in ('USOL','UPUMP','UXPL','UFART','UBTC','UETH','UBONK','UMON','UENA')
                    then substr(token_raw, 2)
                when upper(token_raw) ilike 'HYNA:%'
                    then substr(token_raw, 6)
                else upper(token_raw)
            end as token
        from distinct_tokens
    )
    , date_token_spine as (
        select
            ds.date,
            dt.token
        from {{ ref('dim_date_spine') }} ds
        cross join distinct_tokens_canonical dt
        where ds.date >= '2023-06-13'
          and ds.date < to_date(sysdate())
    )
    , perp_volume_data as (
        select date, trading_volume as perp_volume,
        case
            when upper(token) in ('USOL','UPUMP','UXPL','UFART','UBTC','UETH','UBONK','UMON','UENA')
                then substr(upper(token), 2)
            when upper(token) ilike 'HYNA:%'
                then substr(upper(token), 6)
            else upper(token)
        end as token
        from {{ ref('fact_hyperliquid_perp_volume') }}
    )
    , open_interest_data as (
        select date, open_interest,
        case
            when upper(token) in ('USOL','UPUMP','UXPL','UFART','UBTC','UETH','UBONK','UMON','UENA')
                then substr(upper(token), 2)
            when upper(token) ilike 'HYNA:%'
                then substr(upper(token), 6)
            else upper(token)
        end as token
        from {{ ref('fact_hyperliquid_open_interest') }}
    )
    , daily_transactions_data as (
        select date, count(*) as trades, base_asset as token
        from {{ ref('fact_hyperliquid_perp_trades') }}
        group by date, base_asset
    )
    , perp_dau_data as (
        select date, total_unique_traders, token
        from {{ ref('fact_hyperliquid_perp_dau') }}
    )
    , liquidation_data as (
        select date, token, liquidation
        from {{ ref('fact_hyperliquid_liquidation') }}
    )
    , volume_by_base_asset_and_trade_type as (
        select 
            date
            , case
                when upper(token) in ('UBTC','UETH','USOL','UAVAX','UBNB','UATOM','UDOGE','UBONK','UMON','UPUMP','UXPL','UFART','UENA')
                    then substr(upper(token), 2)
                when upper(token) ilike 'HYNA:%'
                    then substr(upper(token), 6)
                else upper(token)
            end as token
            , trade_type
            , volume
        from {{ ref('fact_hyperliquid_volume_by_base_asset_and_trade_type') }}
    )
    , oi_and_funding_custom_dexs as (
        select date, upper(symbol) as token, open_interest as custom_dex_open_interest, funding_rate
        from {{ ref('fact_hyperliquid_oi_and_funding_custom_dexs') }}
    )
    , combined_data as (
        select
            ds.date
            , ds.token
            , sv.volume as spot_volume
            , pv.perp_volume
            , oi.open_interest
            , tx.trades
            , dau.total_unique_traders
            , liq.liquidation
            , hip3.custom_dex_open_interest
        from date_token_spine ds

        left join open_interest_data oi
            on ds.date = oi.date and ds.token = oi.token

        left join daily_transactions_data tx
            on ds.date = tx.date and ds.token = tx.token

        left join perp_dau_data dau
            on ds.date = dau.date and ds.token = dau.token

        left join perp_volume_data pv
            on ds.date = pv.date and ds.token = pv.token

        left join liquidation_data liq
            on ds.date = liq.date and ds.token = liq.token

        left join oi_and_funding_custom_dexs hip3
            on ds.date = hip3.date and ds.token = hip3.token

        left join volume_by_base_asset_and_trade_type sv
            on ds.date = sv.date
           and ds.token = sv.token
           and sv.trade_type = 'spot'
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
                when sym in ('ETH','BTC','SOL','HYPE') then sym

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
            , sum(spot_volume) as spot_volume
            , sum(perp_volume) as perp_volume
            , sum(open_interest) as open_interest
            , sum(trades) as perp_txns
            , max(total_unique_traders) as perp_dau
            , sum(liquidation) as liquidation
            , sum(custom_dex_open_interest) as hip3_open_interest
        from combined_data
        left join token_groups using (token)
        group by date, token_type
    )

select
    date
    , token_type
    , spot_volume
    , perp_volume
    , coalesce(open_interest, hip3_open_interest) as open_interest
    , perp_txns
    , perp_dau
    , liquidation as perp_liquidation
from combined_data_by_token_group
order by date, token_type