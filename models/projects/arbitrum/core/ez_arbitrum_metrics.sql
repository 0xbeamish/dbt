-- depends_on {{ ref("fact_arbitrum_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="ARBITRUM",
        database="arbitrum",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as ({{ get_fundamental_data_for_chain("arbitrum", "v2") }}),
    date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (SELECT MIN(date) FROM fundamental_data) and to_date(sysdate())
    ),
    market_metrics as ({{ get_coingecko_metrics("arbitrum") }}),
    defillama_data as ({{ get_defillama_metrics("arbitrum") }}),
    stablecoin_data as ({{ get_stablecoin_metrics_by_chain("arbitrum", backfill_date) }}),
    expenses_data as (
        select date, chain, l1_data_cost_native, l1_data_cost
        from {{ ref("fact_arbitrum_l1_data_cost") }}
    ),  -- supply side revenue and fees
    github_data as ({{ get_github_metrics("arbitrum") }}),
    contract_data as ({{ get_contract_metrics("arbitrum") }}),
    nft_metrics as ({{ get_nft_metrics("arbitrum") }}),
    p2p_metrics as ({{ get_p2p_metrics("arbitrum") }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("arbitrum") }}),
    bridge_volume_metrics as (
        select date, bridge_volume as bridge_volume
        from {{ ref("fact_arbitrum_one_bridge_bridge_volume") }}
            where chain is null
    ),
    bridge_daa_metrics as (
        select date, bridge_daa as bridge_daa
        from {{ ref("fact_arbitrum_one_bridge_bridge_daa") }}
    ),
    arbitrum_dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_arbitrum_daily_dex_volumes") }}
    ),
    adjusted_dau_metrics as (
        select date, adj_daus as adjusted_dau
        from {{ ref("ez_arbitrum_adjusted_dau") }}
    ),
    timeboost_fees as (
        select date, timeboost_fees AS timeboost_fees_native, timeboost_fees_usd AS timeboost_fees
        from {{ ref("fact_arbitrum_timeboost_fees") }}
    )
    , unvested_supply as (
        select date, (2694000000 + 1753000000 + 1162000000 + 113000000 + 750000000 - total_vested_supply) as unvested_supply_native
        from {{ ref("ez_arbitrum_circulating_supply_metrics") }}
    )
    , burns_mints as (
        select date, coalesce(SUM(burns_native), 0) as burns_native, coalesce(SUM(mints_native), 0) as mints_native, coalesce(SUM(burns), 0) as burns, coalesce(SUM(mints), 0) as mints, coalesce(SUM(cumulative_burns_native), 0) as cumulative_burns_native, coalesce(SUM(cumulative_mints_native), 0) as cumulative_mints_native, coalesce(SUM(cumulative_burns), 0) as cumulative_burns, coalesce(SUM(cumulative_mints), 0) as cumulative_mints
        from {{ ref("fact_arbitrum_burns_mints") }}
        group by 1
    )
    , foundation_owned_supply as (
        select date, coalesce(native_balance, 0) as foundation_owned_supply_native, coalesce(usd_balance, 0) as foundation_owned_supply
        from {{ ref("fact_arbitrum_owned_supply") }}
        WHERE LOWER(contract_address) = LOWER('0x912ce59144191c1204e64559fe8253a0e49e6548')
        QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY native_balance DESC) = 1
    )
    , application_fees AS (
        SELECT
            DATE_TRUNC(DAY, date) AS date
            , SUM(fees) AS application_fees
        FROM {{ ref("ez_protocol_datahub_by_chain") }}
        WHERE chain = 'arbitrum'
        GROUP BY 1
    )
    , avg_tx_value as (
        select date, avg_tx_value
        from {{ ref("ez_arbitrum_avg_tx_value") }}
    )
    , revenue as (
        select date, revenue_native, revenue
        from {{ ref("fact_arbitrum_revenue") }}
    )

    , protocol_datahub_data AS (
        SELECT
            date,
            sum(lending_deposits) as lending_deposits,
            sum(lending_loans) as lending_loans,
        FROM {{ ref("fact_protocol_datahub_by_chain_gold") }}
        WHERE chain = 'arbitrum'
        GROUP BY 1
    )
    , chain_tvl as (
        {{ get_artemis_tvl_for_chain("arbitrum") }}
    )

select
    date_spine.date
    , 'arbitrum' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , fundamental_data.dau as chain_dau
    , adjusted_dau_metrics.adjusted_dau as adjusted_dau
    , fundamental_data.dau as dau
    , rolling_metrics.wau as chain_wau
    , rolling_metrics.mau as chain_mau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns
    , fundamental_data.avg_txn_fee as chain_avg_txn_fee
    , fundamental_data.median_txn_fee as chain_median_txn_fee
    , arbitrum_dex_volumes.dex_volumes as chain_spot_volume
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , fundamental_data.low_sleep_users
    , fundamental_data.high_sleep_users
    , fundamental_data.sybil_users
    , fundamental_data.non_sybil_users
    , fundamental_data.dau_over_100 as dau_over_100_balance
    , nft_metrics.nft_trading_volume as chain_nft_trading_volume
    , p2p_metrics.p2p_native_transfer_volume
    , p2p_metrics.p2p_token_transfer_volume
    , p2p_metrics.p2p_transfer_volume
    , coalesce(stablecoin_data.artemis_stablecoin_transfer_volume, 0) - coalesce(stablecoin_data.p2p_stablecoin_transfer_volume, 0) as non_p2p_stablecoin_transfer_volume
    , coalesce(arbitrum_dex_volumes.dex_volumes, 0) + coalesce(nft_metrics.nft_trading_volume, 0) + coalesce(p2p_metrics.p2p_transfer_volume, 0) as settlement_volume
    , bridge_volume_metrics.bridge_volume as bridge_volume
    , bridge_daa_metrics.bridge_daa as bridge_dau
    , arbitrum_dex_volumes.dex_volumes
    , arbitrum_dex_volumes.adjusted_dex_volumes as chain_spot_volume_adjusted
    , chain_tvl.chain_tvl
    , chain_tvl.chain_tvl as tvl

    -- Fee Data
    , coalesce(fundamental_data.fees_native, 0) + coalesce(timeboost_fees_native, 0) as fees_native
    , coalesce(fundamental_data.fees, 0) + coalesce(timeboost_fees, 0) as chain_fees
    , coalesce(fundamental_data.fees, 0) + coalesce(timeboost_fees, 0) as fees
    , coalesce(fees_native, 0) - coalesce(l1_data_cost_native, 0) + 0.97 * coalesce(timeboost_fees_native, 0) as treasury_fee_allocation_native  -- supply side: fees paid to squencer - fees paied to l1 (L2 Revenue)
    , coalesce(fees, 0) - coalesce(l1_data_cost, 0) + 0.97 * coalesce(timeboost_fees, 0) as treasury_fee_allocation
    , l1_data_cost_native as l1_fee_allocation_native -- fees paid to l1 by sequencer (L1 Fees)
    , l1_data_cost as l1_fee_allocation
    , timeboost_fees_native as timeboost_fees_native
    , timeboost_fees as timeboost_fees

    -- Financial Statements
    , coalesce(revenue, 0) + 0.97 * coalesce(timeboost_fees, 0) as passive_revenue
    , coalesce(revenue, 0) + 0.97 * coalesce(timeboost_fees, 0) as revenue
    , coalesce(revenue_native, 0) + 0.97 * coalesce(timeboost_fees_native, 0) as revenue_native

    -- Stablecoin metrics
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

    -- Developer Data
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Supply Data
    , burns_mints.mints_native as gross_emissions_native
    , burns_mints.mints as gross_emissions
    , CASE
        WHEN fundamental_data.date > '2023-03-22' THEN 10000000000
        ELSE 0
    END AS max_supply_native
    , CASE
        WHEN fundamental_data.date > '2023-03-22' THEN 10000000000
        ELSE 0
    END AS total_supply_native
    , burns_mints.burns_native as burns_native
    , burns_mints.burns as burns
    , coalesce(total_supply_native, 0) - coalesce(foundation_owned_supply_native, 0) - coalesce(cumulative_burns_native, 0) AS outstanding_supply_native
    , coalesce(total_supply_native, 0) - coalesce(foundation_owned_supply_native, 0) - coalesce(cumulative_burns_native, 0) - coalesce(unvested_supply_native, 0) AS circulating_supply_native

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_fdv
    , market_metrics.token_turnover_circulating

    -- Bespoke Metrics
    , coalesce(fees, 0) + coalesce(settlement_volume, 0) + coalesce(application_fees.application_fees, 0) as total_economic_activity
    , avg.avg_tx_value AS average_transaction_value

    -- Lending Data
    , protocol_datahub_data.lending_deposits as chain_lending_deposits
    , protocol_datahub_data.lending_loans as chain_lending_loans

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join market_metrics using (date)
left join defillama_data using (date)
left join stablecoin_data using (date)
left join expenses_data using (date)
left join github_data using (date)
left join contract_data using (date)
left join nft_metrics using (date)
left join p2p_metrics using (date)
left join rolling_metrics using (date)
left join bridge_volume_metrics using (date)
left join bridge_daa_metrics using (date)
left join arbitrum_dex_volumes using (date)
left join adjusted_dau_metrics using (date)
left join timeboost_fees using (date)
left join unvested_supply using (date)
left join burns_mints using (date)
left join foundation_owned_supply using (date)
left join application_fees using (date)
left join avg_tx_value avg using (date)
left join revenue using (date)
left join protocol_datahub_data using (date)
left join chain_tvl using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
