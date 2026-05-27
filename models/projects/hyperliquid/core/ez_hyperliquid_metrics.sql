{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key=["date", "artemis_id"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- backfill_date can be set via --vars for manual overrides; otherwise defaults to 7-day healing window
-- to account for late-arriving data from the Hyperliquid stats API (txn counts, open interest, etc.)
{% set backfill_date = var("backfill_date", None) %}

with perp_volume_data as (
    select date, sum(trading_volume) as perp_volume, chain
    from {{ ref("fact_hyperliquid_perp_volume") }}
    group by date, chain
)
, hip3_data as (
    select
        date,
        sum(volume) as perp_volume,
        sum(fees) as hip3_perp_fees,
        sum(perp_txns) as hip3_perp_txns,
        sum(open_interest) as hip3_open_interest
    from {{ ref("fact_hyperliquid_hip3_metrics") }}
    group by date
)
, hip3_dau_data as (
    select date, native_only_dau, hip3_dau
    from {{ ref("fact_hyperliquid_dau_breakdown") }}
)
, unique_traders_data as (
    select date, max(total_unique_traders) as unique_traders, chain
    from {{ ref("fact_hyperliquid_perp_dau") }}
    group by date, chain
)
, daily_transactions_data as (
    select date, count(*) as trades, 'hyperliquid' as chain
    from {{ ref("fact_hyperliquid_perp_trades") }}
    group by date
)
, fees_data as (
    select date, chain, trading_fees as trading_fees, spot_fees as spot_fees, perp_fees as perp_fees
    from {{ ref("fact_hyperliquid_fees") }}
)
, hypercore_spot_burns_data as (
    select date, chain, hypercore_burns_native
    from {{ ref("fact_hyperliquid_hypercore_burns") }}
)
, daily_assistance_fund_data as (
    select date, daily_balance as daily_buybacks_native, balance as assistance_fund_balance, chain
    from {{ ref("fact_hyperliquid_assistance_fund_balance") }}
)
, hype_staked_data as (
    -- snapshot data only starts as early as 2024-01-06
    select date, chain, avg(staked_hype) as staked_hype, avg(num_stakers) as num_stakers
    from {{ ref("fact_hyperliquid_hype_staked") }}
    GROUP BY date, chain
)
, spot_trading_volume_data as (
    select date, spot_trading_volume, chain
    from {{ ref("fact_hyperliquid_spot_trading_volume") }}
)
, first_principles_supply_data as (
    -- emissions_native column of this seed is empty (0 across all rows),
    -- so gross_emissions_native is derived from uncreated_tokens below.
    select
        date,
        premine_unlocks_native,
    from {{ref('fact_hyperliquid_daily_supply_data')}}
)
, hyperliquid_api_supply_data as (
    -- gross_emissions_native = previous-day futureEmissions reserve minus
    -- today's. The lag is on RAW uncreated_tokens (not the COALESCEd one)
    -- so a future row where the API snapshot hasn't landed yet emits NULL
    -- rather than a spurious ~415M HYPE delta against COALESCE(NULL, 0).
    -- Raw API ingest began 2025-06-16 and earlier dates are backfilled to
    -- that snapshot, so the first real decrement is on 2025-06-17.
    select
        date
        , coalesce(max_supply_native, 0) as max_supply_native
        , coalesce(uncreated_tokens, 0) as uncreated_tokens
        , coalesce(total_supply_native, 0) as total_supply_native
        , coalesce(burn_tokens, 0) as burn_tokens
        , coalesce(foundation_owned_balances, 0) as foundation_owned_balances
        , coalesce(issued_supply_native, 0) as issued_supply_native
        , coalesce(unvested_tokens, 0) as unvested_tokens
        , coalesce(net_supply_change_native, 0) as net_supply_change_native
        , coalesce(circulating_supply_native, 0) as circulating_supply_native
        , case
            when date < '2025-06-17' then null
            else lag(uncreated_tokens) over (order by date) - uncreated_tokens
          end as gross_emissions_native
    from {{ref('fact_hyperliquid_supply_data')}}
)
, tvl_data as (
    select date, perp_tvl, spot_tvl, tvl as protocol_tvl
    from {{ ref("fact_hyperliquid_tvl") }}
)
, market_metrics as (
    ({{ get_coingecko_metrics("hyperliquid") }})
)
, auction_fees_data as (
    select
        date,
        -- USD-normalized total (HYPE is converted using price; USDC ~ USD)
        sum(
          case
            when auction_fees < 0 then abs(auction_fees) * market_metrics.price  -- HYPE→USD
            else auction_fees                                                    -- USDC≈USD
          end
        ) as auction_fees
    from {{ ref("fact_hyperliquid_auction_fees") }}
    left join market_metrics using (date)
    group by date

)
, hyperevm_fundamental_metrics_data as (
    select date, chain, daa, txns, hyperevm_burns, hyperevm_burns_native
    from {{ ref("fact_hyperliquid_hyperevm_fundamental_metrics") }}
)
, priority_fees_data as (
    select date, sum(priority_fees_native) as priority_fees_native
    from {{ ref("fact_hyperliquid_priority_fees_by_coin") }}
    group by date
)

, chain_tvl as (
    {{ get_artemis_tvl_for_chain('hyperevm') }}
)

, new_users_data as (
    select date, new_users
    from {{ ref("fact_hyperliquid_new_users") }}
)
, open_interest_data as (
    select date, sum(open_interest) as open_interest, chain
    from {{ ref("fact_hyperliquid_open_interest") }}
    group by date, chain
)
, oi_and_funding_data as (
    select date, sum(open_interest) as open_interest
    from {{ ref("fact_hyperliquid_oi_and_funding") }}
    group by date
)
, liquidation_data as (
    select date, sum(liquidation) as liquidation
    from {{ ref("fact_hyperliquid_liquidation") }}
    group by date
)
, chain_spot_volume_data as (
    select date, sum(daily_volume) as chain_spot_volume, sum(daily_volume_adjusted) as chain_spot_volume_adjusted
    from {{ ref("fact_hyperliquid_daily_dex_volumes") }}
    group by date
)
, protocol_datahub_data as (
    select
        date,
        sum(lending_deposits) as lending_deposits,
        sum(lending_loans) as lending_loans,
    from {{ ref("fact_protocol_datahub_by_chain_gold") }}
    where chain = 'hyperevm'
    group by 1
)
, coinglass_etf_metrics as (
    select
        date,
        sum(etf_flows) as etf_flows,
        sum(etf_flows_native) as etf_flows_native,
        sum(etf_aum) as etf_aum,
        sum(etf_aum_native) as etf_aum_native
    from {{ ref("agg_coinglass_etf_metrics_by_ticker") }}
    where asset = 'hyperliquid'
    group by date
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'perp_volume_data'
            , 'hip3_data'
            , 'hip3_dau_data'
            , 'unique_traders_data'
            , 'daily_transactions_data'
            , 'fees_data'
            , 'hypercore_spot_burns_data'
            , 'daily_assistance_fund_data'
            , 'hype_staked_data'
            , 'spot_trading_volume_data'
            , 'first_principles_supply_data'
            , 'hyperliquid_api_supply_data'
            , 'tvl_data'
            , 'market_metrics'
            , 'auction_fees_data'
            , 'hyperevm_fundamental_metrics_data'
            , 'priority_fees_data'
            , 'chain_tvl'
            , 'new_users_data'
            , 'open_interest_data'
            , 'oi_and_funding_data'
            , 'liquidation_data'
            , 'chain_spot_volume_data'
            , 'protocol_datahub_data'
            , 'coinglass_etf_metrics'
        ]
    ) }}
)
select
    date_spine.date
    , 'hyperliquid' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , coalesce(unique_traders_data.unique_traders, 0)::string as perp_dau
    , coalesce(hyperevm_data.daa, 0) as chain_dau
    , coalesce(unique_traders_data.unique_traders, 0)::string + coalesce(hyperevm_data.daa, 0) as dau
    , daily_transactions_data.trades as perp_txns
    , hyperevm_data.txns as chain_txns
    , coalesce(daily_transactions_data.trades, 0) + coalesce(hyperevm_data.txns, 0) as txns
    , perp_volume_data.perp_volume
    , hip3_data.perp_volume as hip3_perp_volume
    , perp_volume_data.perp_volume - coalesce(hip3_data.perp_volume, 0) as perp_volume_excluding_hip3
    , coalesce(hip3_dau_data.native_only_dau, unique_traders_data.unique_traders, 0) as perp_dau_excluding_hip3
    , coalesce(daily_transactions_data.trades, 0) - coalesce(hip3_data.hip3_perp_txns, 0) as perp_txns_excluding_hip3
    , spot_trading_volume_data.spot_trading_volume as spot_volume
    , chain_spot_volume_data.chain_spot_volume as chain_spot_volume
    , chain_spot_volume_data.chain_spot_volume_adjusted as chain_spot_volume_adjusted
    , coalesce(perp_volume_data.perp_volume, 0) + coalesce(spot_trading_volume_data.spot_trading_volume, 0) as volume
    , tvl_data.perp_tvl as perp_tvl
    , tvl_data.spot_tvl as spot_tvl
    , chain_tvl.chain_tvl
    , chain_tvl.chain_tvl as tvl
    , hype_staked_data.num_stakers
    , hype_staked_data.staked_hype as total_staked_native
    , hype_staked_data.staked_hype * market_metrics.price as total_staked
    , liquidation_data.liquidation as perp_liquidation

    -- Fee Data
    , hip3_data.hip3_perp_fees as hip3_perp_fees
    , nullif(coalesce(fees_data.perp_fees, 0) + coalesce(hip3_data.hip3_perp_fees, 0), 0) as perp_fees
    , nullif(coalesce(fees_data.perp_fees, 0), 0) as perp_fees_excluding_hip3
    , fees_data.spot_fees
    , auction_fees_data.auction_fees
    , hyperevm_data.hyperevm_burns_native * market_metrics.price as chain_fees -- A portion of HyperEVM fees are burned
    , priority_fees_data.priority_fees_native as priority_fees_native
    , priority_fees_data.priority_fees_native * market_metrics.price as priority_fees
    -- `fees` is the base Artemis applies its service fee share to, so it must
    -- exclude burned economic value (priority fees) that isn't captured as protocol revenue.
    , nullif(coalesce(fees_data.trading_fees, 0) + coalesce(chain_fees, 0) + coalesce(auction_fees_data.auction_fees, 0), 0) as fees -- trading fees = (spot + perp) + auction fees
    -- Service fee share: 3% of fees pre-2025-08-30, 1% after — mirrors the AF buyback bump from 97% to 99%.
    , fees * case when date_spine.date < '2025-08-30' then 0.03 else 0.01 end as service_fee_allocation
    , chain_fees / nullif(chain_txns, 0) as chain_avg_txn_fee
    , coalesce(hypercore_spot_burns_data.hypercore_burns_native, 0) + coalesce(hyperevm_data.hyperevm_burns_native, 0) + coalesce(priority_fees_data.priority_fees_native, 0) as burned_fees_allocation_native
    , (coalesce(hypercore_spot_burns_data.hypercore_burns_native, 0) + coalesce(hyperevm_data.hyperevm_burns_native, 0) + coalesce(priority_fees_data.priority_fees_native, 0)) * market_metrics.price as burned_fees_allocation
    , daily_assistance_fund_data.daily_buybacks_native * market_metrics.price as buyback_fee_allocation -- 99% of trading fees are bought back to the Assistance Fund (raised from 97% on 2025-08-30)

    -- Financial Statements
    , daily_assistance_fund_data.daily_buybacks_native as buybacks_native
    , daily_assistance_fund_data.daily_buybacks_native * market_metrics.price as buybacks
    , (coalesce(daily_assistance_fund_data.daily_buybacks_native, 0) + coalesce(hypercore_spot_burns_data.hypercore_burns_native, 0) + coalesce(hyperevm_data.hyperevm_burns_native, 0) + coalesce(priority_fees_data.priority_fees_native, 0)) * market_metrics.price as passive_revenue -- (buybacks + hypercore burns + hyperevm burns + order priority fees) * HYPE price
    , (coalesce(daily_assistance_fund_data.daily_buybacks_native, 0) + coalesce(hypercore_spot_burns_data.hypercore_burns_native, 0) + coalesce(hyperevm_data.hyperevm_burns_native, 0) + coalesce(priority_fees_data.priority_fees_native, 0)) * market_metrics.price as revenue -- (buybacks + hypercore burns + hyperevm burns + order priority fees) * HYPE price

    -- Supply Data
    , hyperliquid_api_supply_data.gross_emissions_native
    , hyperliquid_api_supply_data.max_supply_native
    , coalesce(hypercore_spot_burns_data.hypercore_burns_native, 0) + coalesce(hyperevm_data.hyperevm_burns_native, 0) + coalesce(priority_fees_data.priority_fees_native, 0) as burns_native
    , hyperliquid_api_supply_data.total_supply_native
    , hyperliquid_api_supply_data.issued_supply_native as outstanding_supply_native
    , first_principles_supply_data.premine_unlocks_native
    , hyperliquid_api_supply_data.circulating_supply_native

    -- Lending Data
    , protocol_datahub_data.lending_deposits as chain_lending_deposits
    , protocol_datahub_data.lending_loans as chain_lending_loans

    -- ETF Data (Coinglass API)
    , coinglass_etf_metrics.etf_flows
    , coinglass_etf_metrics.etf_flows_native
    , coinglass_etf_metrics.etf_aum
    , coinglass_etf_metrics.etf_aum_native
    , coinglass_etf_metrics.etf_aum / nullif(market_metrics.market_cap, 0) as etf_aum_to_mcap

    -- Token Turnover
    , market_metrics.token_turnover_fdv
    , market_metrics.token_turnover_circulating

    -- Bespoke Metrics
    , COALESCE(open_interest_data.open_interest, oi_and_funding_data.open_interest) as open_interest
    , COALESCE(open_interest_data.open_interest, oi_and_funding_data.open_interest) - coalesce(hip3_data.hip3_open_interest, 0) as open_interest_excluding_hip3
    , new_users_data.new_users as new_users
    , revenue / dau as average_revenue_per_user
    , revenue / volume as take_rate
    , txns / dau as transactions_per_user
    , COALESCE(open_interest_data.open_interest, oi_and_funding_data.open_interest) / perp_volume_data.perp_volume as oi_by_volume_ratio

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join market_metrics using(date)
left join unique_traders_data using(date)
left join daily_transactions_data using(date)
left join fees_data using(date)
left join hypercore_spot_burns_data using(date)
left join hyperevm_fundamental_metrics_data hyperevm_data using(date)
left join priority_fees_data using(date)
left join first_principles_supply_data using(date)
left join hyperliquid_api_supply_data using(date)
left join auction_fees_data using(date)
left join hype_staked_data using(date)
left join perp_volume_data using(date)
left join spot_trading_volume_data using(date)
left join daily_assistance_fund_data using(date)
left join tvl_data using(date)
left join chain_tvl using(date)
left join new_users_data using(date)
left join open_interest_data using(date)
left join oi_and_funding_data using(date)
left join liquidation_data using(date)
left join chain_spot_volume_data using(date)
left join protocol_datahub_data using(date)
left join coinglass_etf_metrics using(date)
left join hip3_data using(date)
left join hip3_dau_data using(date)
where true
-- 7-day healing window: Hyperliquid's daily_trades_by_coin API can be delayed, causing NULL perp_txns
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=7) }}
and date_spine.date < to_date(sysdate())
qualify row_number() over (partition by date_spine.date order by date_spine.date) = 1
