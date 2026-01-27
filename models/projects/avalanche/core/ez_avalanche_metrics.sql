-- depends_on {{ ref("fact_avalanche_transactions_v2") }}
-- depends_on {{ ref('fact_avalanche_amount_staked_silver') }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="AVALANCHE",
        database="avalanche",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

-- amending lookback because staking_data can arrive more than 2 days late
{% set backfill_date = var("backfill_date", modules.datetime.date.today() - modules.datetime.timedelta(days=4)) %}

with fundamental_data as (
    select * from {{ ref("fact_avalanche_fundamental_data") }}
)
, price_data as ({{ get_coingecko_metrics("avalanche-2") }})
, defillama_data as ({{ get_defillama_metrics("avalanche") }})
, stablecoin_data as ({{ get_stablecoin_metrics_by_chain("avalanche", backfill_date) }})
, staking_data as ({{ get_staking_metrics("avalanche") }})
, github_data as ({{ get_github_metrics("avalanche") }})
, contract_data as ({{ get_contract_metrics("avalanche") }})
, issuance_data as (
    select date, validator_rewards as issuance
    from {{ ref("fact_avalanche_validator_rewards_silver") }}
)
, nft_metrics as ({{ get_nft_metrics("avalanche") }})
, p2p_metrics as ({{ get_p2p_metrics("avalanche") }})
, rolling_metrics as ({{ get_rolling_active_address_metrics("avalanche") }})
, bridge_volume_metrics as (
    select date, bridge_volume
    from {{ ref("fact_avalanche_bridge_bridge_volume") }}
    where chain is null
),
bridge_flows_metrics as (
    select date, SUM(inflow) as inflow, SUM(outflow) as outflow
    from {{ ref("fact_avalanche_bridge_bridge_volume") }}
    where chain is not null
    group by 1
)
, bridge_daa_metrics as (
    select date, bridge_daa
    from {{ ref("fact_avalanche_bridge_bridge_daa") }}
)
, avalanche_c_dex_volumes as (
    select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
    from {{ ref("fact_avalanche_c_daily_dex_volumes") }}
)
, issued_supply_metrics as (
    select
        date,
        max_supply as max_supply_native,
        total_supply as total_supply_native,
        issued_supply as issued_supply_native,
        circulating_supply_native as circulating_supply_native
    from {{ ref('fact_avalanche_issued_supply_and_float') }}
)
, date_spine as (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date between '2014-04-13' AND to_date(sysdate()) -- Dev data goes back to 2014
)
, protocol_datahub_data AS (
    SELECT
        DATE_TRUNC(DAY, date) AS date
        , SUM(COALESCE(fees, 0)) AS application_fees
        , SUM(lending_deposits) AS lending_deposits
        , SUM(lending_loans) AS lending_loans
    FROM {{ ref("ez_protocol_datahub_by_chain") }}
    WHERE chain = 'avalanche'
    GROUP BY 1
)

select
    staking_data.date
    , 'avalanche' as artemis_id

    --Market Data
    , price
    , market_cap as market_cap
    , fdmc

    --Chain Data
    , dau AS chain_dau
    , dau
    , wau AS chain_wau
    , wau
    , mau AS chain_mau
    , mau
    , txns AS chain_txns
    , txns
    , avg_txn_fee AS chain_avg_txn_fee
    , median_txn_fee AS chain_median_txn_fee
    , tvl
    , returning_users
    , new_users
    , sybil_users
    , non_sybil_users
    , low_sleep_users
    , high_sleep_users
    , dau_over_100 AS dau_over_100_balance
    , total_staked_native AS total_staked_native
    , total_staked_usd AS total_staked
    , dune_dex_volumes_avalanche_c.dex_volumes AS chain_spot_volume
    , dune_dex_volumes_avalanche_c.adjusted_dex_volumes AS chain_spot_volume_adjusted
    , nft_trading_volume AS chain_nft_trading_volume
    , p2p_native_transfer_volume
    , p2p_token_transfer_volume
    , p2p_transfer_volume
    , coalesce(artemis_stablecoin_transfer_volume, 0) - coalesce(stablecoin_data.p2p_stablecoin_transfer_volume, 0) as non_p2p_stablecoin_transfer_volume
    , coalesce(dune_dex_volumes_avalanche_c.dex_volumes, 0) + coalesce(nft_trading_volume, 0) + coalesce(p2p_transfer_volume, 0) as settlement_volume
    , coalesce(fees, 0) + coalesce(settlement_volume, 0) + coalesce(protocol_datahub_data.application_fees, 0) as total_economic_activity

    --Fee Data
    , fees_native
    , case when fees is null then fees_native * price else fees end as chain_fees
    , case when fees is null then fees_native * price else fees end as fees

    --Fee Allocation
    , case when fees is null then fees_native * price else fees end as burned_fee_allocation

    --Financial Statements
    , fees as passive_revenue -- All fees are burned (https://build.avax.network/docs/api-reference/guides/txn-fees)
    , fees as revenue
    , fees_native as revenue_native

    --Supply Data
    , issuance * price AS gross_emissions
    , issued_supply_metrics.max_supply_native
    , issued_supply_metrics.total_supply_native
    , issued_supply_metrics.issued_supply_native as outstanding_supply_native
    , issued_supply_metrics.circulating_supply_native

    --Stablecoin Data
    , stablecoin_total_supply
    , stablecoin_txns
    , stablecoin_dau
    , stablecoin_transfer_volume
    , stablecoin_tokenholder_count
    , artemis_stablecoin_txns
    , artemis_stablecoin_dau
    , artemis_stablecoin_transfer_volume
    , p2p_stablecoin_tokenholder_count
    , p2p_stablecoin_txns
    , p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume

    --Developer Data
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem
    , weekly_contracts_deployed
    , weekly_contract_deployers

    --Bridge Data
    , bridge_volume_metrics.bridge_volume
    , bridge_flows_metrics.inflow
    , bridge_flows_metrics.outflow
    , bridge_daa

    , protocol_datahub_data.lending_deposits as chain_lending_deposits
    , protocol_datahub_data.lending_loans as chain_lending_loans

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from staking_data
left join fundamental_data on staking_data.date = fundamental_data.date
left join price_data on staking_data.date = price_data.date
left join defillama_data on staking_data.date = defillama_data.date
left join stablecoin_data on staking_data.date = stablecoin_data.date
left join github_data on staking_data.date = github_data.date
left join contract_data on staking_data.date = contract_data.date
left join issuance_data on staking_data.date = issuance_data.date
left join nft_metrics on staking_data.date = nft_metrics.date
left join p2p_metrics on staking_data.date = p2p_metrics.date
left join rolling_metrics on staking_data.date = rolling_metrics.date
left join bridge_volume_metrics on staking_data.date = bridge_volume_metrics.date
left join bridge_daa_metrics on staking_data.date = bridge_daa_metrics.date
left join bridge_flows_metrics on staking_data.date = bridge_flows_metrics.date
left join avalanche_c_dex_volumes as dune_dex_volumes_avalanche_c on staking_data.date = dune_dex_volumes_avalanche_c.date
left join issued_supply_metrics on staking_data.date = issued_supply_metrics.date
left join protocol_datahub_data on staking_data.date = protocol_datahub_data.date
where true
{{ ez_metrics_incremental("staking_data.date", backfill_date) }}
and staking_data.date < to_date(sysdate())
