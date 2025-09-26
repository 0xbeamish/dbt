-- depends_on {{ ref("fact_tron_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="BAM_TRANSACTION_XLG",
        database="tron",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with fundamental_data as (
    {{ get_fundamental_data_for_chain("tron", "v2") }}
)
, market_metrics as ({{ get_coingecko_metrics("tron") }})
, defillama_data as ({{ get_defillama_metrics("tron") }})
, stablecoin_data as ({{ get_stablecoin_metrics_by_chain("tron", backfill_date) }})
, github_data as ({{ get_github_metrics("tron") }})
, p2p_metrics as ({{ get_p2p_metrics("tron") }})
, rolling_metrics as ({{ get_rolling_active_address_metrics("tron") }})
, token_incentives as (
    select 
        date,
        sum(token_incentives) as token_incentives,
    from {{ ref("fact_tron_token_incentives") }}
    group by date
)
, issued_supply_metrics as (
    select
        date,
        max_supply_to_date as max_supply_native,
        total_supply as total_supply_native,
        issued_supply as issued_supply_native,
        floating_supply as circulating_supply_native,
    from {{ ref("fact_tron_issued_supply_and_float") }}
)
, application_fees AS (
    SELECT 
        DATE_TRUNC(DAY, date) AS date 
        , SUM(COALESCE(fees, 0)) AS application_fees
    FROM {{ ref("ez_protocol_datahub_by_chain") }}
    WHERE chain = 'tron'
    GROUP BY 1
)
, token_transfer_volume as (
    select 
        block_timestamp::date as date,
        sum(amount) as token_transfer_volume
    from {{ ref("fact_tron_token_transfers") }}
    group by date
)
, mints_and_burns as (
    select
        date,
        trx_created as mints_native,
        trx_burned as burns_native,
    from {{ ref("fact_tron_mints_and_burns") }}
)

, stablecoin_fees_data AS ({{ get_stablecoin_fees("tron") }})


select
    coalesce(
        fundamental_data.date,
        market_metrics.date,
        defillama_data.date,
        stablecoin_data.date,
        github_data.date
    ) as date
    , 'tron' as artemis_id

    --Market Data
    , market_metrics.price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc

    --Usage Data
    , dau AS chain_dau
    , dau
    , wau AS chain_wau
    , wau
    , mau AS chain_mau
    , mau
    , tvl
    , txns AS chain_txns
    , txns
    , avg_txn_fee AS chain_avg_txn_fee
    , median_txn_fee AS chain_median_txn_fee
    , median_txn_fee
    , returning_users
    , new_users
    , p2p_native_transfer_volume
    , p2p_token_transfer_volume
    , p2p_transfer_volume
    , token_transfer_volume
    , case 
        when artemis_stablecoin_transfer_volume / token_transfer_volume > 1 
        then .999
        else artemis_stablecoin_transfer_volume / token_transfer_volume 
    end as stablecoin_token_transfer_volume_percentage --percentage of total token transfer volume (not including TRX) that are stablecoins
    , dex_volumes AS chain_spot_volume
    , coalesce(artemis_stablecoin_transfer_volume, 0) - coalesce(stablecoin_data.p2p_stablecoin_transfer_volume, 0) as non_p2p_stablecoin_transfer_volume
    , coalesce(dex_volumes, 0) + coalesce(p2p_transfer_volume, 0) as settlement_volume
    , coalesce(fees, 0) + coalesce(settlement_volume, 0) + coalesce(application_fees.application_fees, 0) as total_economic_activity

    --Fee Data
    , fees_native as fees_native
    , fees as chain_fees
    , fees as fees

    --Fee Allocation
    , fees AS burned_fee_allocation

    --Financial Statement
    , fees_native as revenue_native
    , fees as passive_revenue
    , fees as revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , coalesce(revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings
    
     --Supply Data
    , mints_and_burns.mints_native
    , mints_and_burns.burns_native
    , issued_supply_metrics.max_supply_native
    , issued_supply_metrics.total_supply_native
    , issued_supply_metrics.issued_supply_native as outstanding_supply_native
    , issued_supply_metrics.circulating_supply_native
   
    --Developer Data
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem

    --Stablecoin Data
    , stablecoin_total_supply
    , stablecoin_total_supply - LAG(stablecoin_total_supply, 1) OVER (ORDER BY fundamental_data.date) AS stablecoin_total_supply_change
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

    -- Stablecoin Fees
    , stablecoin_fees_data.stablecoin_fees
    , stablecoin_fees_data.stablecoin_fees_native
    , stablecoin_fees_data.avg_stablecoin_fees
    , stablecoin_fees_data.avg_stablecoin_fees_native
    , stablecoin_fees_data.median_stablecoin_fees
    , stablecoin_fees_data.median_stablecoin_fees_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from fundamental_data
left join market_metrics on fundamental_data.date = market_metrics.date
left join defillama_data on fundamental_data.date = defillama_data.date
left join stablecoin_data on fundamental_data.date = stablecoin_data.date
left join github_data on fundamental_data.date = github_data.date
left join p2p_metrics on fundamental_data.date = p2p_metrics.date
left join rolling_metrics on fundamental_data.date = rolling_metrics.date
left join token_incentives on fundamental_data.date = token_incentives.date
left join issued_supply_metrics on fundamental_data.date = issued_supply_metrics.date
left join application_fees on fundamental_data.date = application_fees.date
left join token_transfer_volume on fundamental_data.date = token_transfer_volume.date
left join mints_and_burns on fundamental_data.date = mints_and_burns.date
left join stablecoin_fees_data on fundamental_data.date = stablecoin_fees_data.date
where true
{{ ez_metrics_incremental('fundamental_data.date', backfill_date) }}
and fundamental_data.date < to_date(sysdate())
