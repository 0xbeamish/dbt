{{
    config(
        materialized="incremental",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,

        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2020-12-03' AND date < to_date(sysdate())
    )
    , aave_key_lending_metrics AS (
        SELECT
            date
            , SUM(borrows_usd) as outstanding_supply
            , SUM(supply_usd) as net_deposits
            -- Tokens with no deposits but active borrows (e.g. GHO, which is minted/borrowed
            -- as a CDP stablecoin, not supplied by depositors) would produce negative TVL.
            -- Floor these to 0 so they don't drag down the aggregate.
            , SUM(
                CASE
                    WHEN coalesce(supply_usd, 0) <= 0 AND coalesce(borrows_usd, 0) > 0 THEN 0
                    ELSE coalesce(supply_usd, 0) - coalesce(borrows_usd, 0)
                END
            ) as tvl
            , SUM(deposit_revenue) as supply_side_deposit_revenue
            , SUM(interest_rate_fees) as interest_rate_fees
            , SUM(reserve_factor_revenue) as reserve_factor_revenue
        FROM {{ref("fact_aave_deposits_borrows_lender_revenue")}}
        GROUP BY 1
    )
    , aave_flashloan_fees AS (
        SELECT
            date
            , SUM(amount) AS flashloan_fees
        FROM {{ref("fact_aave_all_flashloan_fees")}}
        GROUP BY 1
    )
    , liquidation_data as(
        SELECT
            date
            , SUM(protocol_fee) AS liquidation_fee
            , SUM(liquidation_bonus) AS liquidation_bonus
            , SUM(liquidated_collateral_amount) AS liquidations
        FROM {{ref("fact_aave_liquidations")}}
        GROUP BY 1
    )
    , aave_ecosystem_incentives AS (
        SELECT
            date
            , SUM(amount) AS ecosystem_incentives
        FROM {{ref("fact_aave_ecosystem_incentives")}}
        GROUP BY 1
    )
    , aave_treasury AS (
        SELECT * FROM {{ref("fact_aave_aavura_treasury")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_collector")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_safety_module")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_ecosystem_reserve")}}
    )
    , treasury AS (
        SELECT
            date
            , sum(amount_usd) as treasury
            , sum(case when lower(token_address) = lower('0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9') then amount_usd
                end) as own_token_treasury
            , sum(case when lower(token_address) = lower('0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9') then amount_nominal
                end) as own_token_treasury_native
            , sum(case when lower(token_address) <> lower('0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9') then amount_usd
                end) as net_treasury
        FROM aave_treasury
        GROUP BY 1
    )
    , aave_net_treasury AS (
        SELECT * FROM {{ref("fact_aave_v2_collector")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_aavura_treasury")}}
    )
    , net_treasury_data AS (
        SELECT
            date
            , SUM(amount_usd) AS net_treasury_value
        FROM aave_net_treasury
        GROUP BY 1
    )
    , dao_trading_revenue AS (
        SELECT
            date
            , SUM(trading_fees_usd) AS trading_fees
        FROM {{ ref("fact_aave_dao_balancer_trading_fees")}}
        GROUP BY 1
    )
    , safety_incentives AS (
        SELECT
            date
            , SUM(amount_usd) AS safety_incentives
        FROM {{ ref("fact_aave_dao_safety_incentives")}}
        GROUP BY 1
    )
    , gho_treasury_revenue AS (
        SELECT
            date
            , SUM(reserve_factor_revenue) AS gho_revenue
        FROM {{ ref("fact_aave_deposits_borrows_lender_revenue")}}
        WHERE lower(token_address) = lower('0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f')
        GROUP BY 1
    )
    , issued_supply_metrics as (
        select
            date,
            max_supply as max_supply_native,
            total_supply_to_date as total_supply_native,
            issued_supply as outstanding_supply_native,
            circulating_supply as circulating_supply_native
        from {{ ref('fact_aave_issued_supply_and_float') }}
    )

    , aave_token_holders as (
        select
            date
            , token_holder_count
        FROM {{ ref("fact_aave_token_holders")}}
    )
    , market_data AS ({{ get_coingecko_metrics("aave") }})
    , active_revenue as (
        select
            date
            , active_revenue
        from {{ ref("fact_aave_active_revenue")}}
    )
    , dau_txns as (
        SELECT
            date
            , sum(dau) as dau
            , sum(txns) as txns
        FROM {{ ref('fact_aave_dau_txns') }}
        group by 1
    )

    , buybacks as (
        select
            date
            , sum(buybacks) as buybacks
            , sum(buybacks_native) as buybacks_native
        from {{ ref('fact_aave_buybacks') }}
        group by 1
    )
    , net_emissions_holder_revenue as (
        with daily_values AS (
            SELECT
                ds.date
                , COALESCE(aave_key_lending_metrics.reserve_factor_revenue,0) + COALESCE(liquidation_data.liquidation_fee,0)
                    + COALESCE(dao_trading_revenue.trading_fees, 0) as holder_revenue
                , COALESCE(aave_ecosystem_incentives.ecosystem_incentives, 0) + COALESCE(safety_incentives.safety_incentives, 0) AS net_emissions
            FROM date_spine ds
            LEFT JOIN safety_incentives using (date)
            LEFT JOIN aave_ecosystem_incentives using (date)
            LEFT JOIN aave_key_lending_metrics using (date)
            LEFT JOIN liquidation_data using (date)
            LEFT JOIN dao_trading_revenue using (date)
        )

        SELECT
            date,  -- Start of month (e.g., 2025-12-01)
            SUM(net_emissions) OVER (
                ORDER BY date
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS trailing_30d_emissions,
            SUM(holder_revenue) OVER (
                ORDER BY date
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS trailing_30d_revenue,

            -- Metrics to be used in ez metrics below
            trailing_30d_revenue - trailing_30d_emissions as token_holder_value_accrual,

            trailing_30d_emissions / nullif(trailing_30d_revenue, 0) AS net_emissions_to_holder_revenue
        FROM daily_values
        QUALIFY date = date_trunc(month, date) -- Can toggle here if we want to make this quarterly
    )
    , stablecoin_issuer_metrics as ({{ get_stablecoin_metrics_by_issuer(('GHO',), 'aave', backfill_date) }})

SELECT
    date_spine.date
    , 'aave' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , aave_key_lending_metrics.outstanding_supply AS lending_loans
    , aave_key_lending_metrics.net_deposits AS lending_deposits
    , aave_key_lending_metrics.outstanding_supply + aave_key_lending_metrics.tvl AS lending_loan_capacity
    , coalesce(aave_key_lending_metrics.net_deposits, 0) - coalesce(aave_key_lending_metrics.outstanding_supply, 0) AS lending_borrowing_capacity
    , aave_key_lending_metrics.tvl AS lending_tvl
    , aave_key_lending_metrics.tvl AS tvl
    , aave_token_holders.token_holder_count
    , dau_txns.dau as dau -- BAM DAU
    , dau_txns.txns as txns -- BAM TXNS
    , liquidation_data.liquidations AS lending_liquidations
    , liquidation_data.liquidation_bonus AS lending_liquidation_bonus

    -- Fee Data
    , aave_key_lending_metrics.interest_rate_fees AS lending_interest_fees
    , aave_key_lending_metrics.supply_side_deposit_revenue AS deposit_fees
    , aave_flashloan_fees.flashloan_fees
    , gho_treasury_revenue.gho_revenue AS gho_fees
    , dao_trading_revenue.trading_fees AS dao_trading_revenue
    , liquidation_data.liquidation_fee AS liquidation_fees
    , aave_key_lending_metrics.reserve_factor_revenue AS reserve_factor_fees
    , COALESCE(aave_key_lending_metrics.interest_rate_fees, 0)
        + COALESCE(aave_flashloan_fees.flashloan_fees, 0)
        + coalesce(liquidation_data.liquidation_bonus, 0) -- Seen as a fee paid by the user being liquidated
        AS fees -- Note that GHO related fees are included in the lending_interest_fees
    , COALESCE(aave_key_lending_metrics.supply_side_deposit_revenue, 0) + COALESCE(aave_flashloan_fees.flashloan_fees, 0) AS lp_fee_allocation
    , dao_trading_revenue.trading_fees AS dao_fee_allocation
    , COALESCE(aave_key_lending_metrics.reserve_factor_revenue, 0) + coalesce(liquidation_data.liquidation_fee, 0) AS treasury_fee_allocation
    , liquidation_data.liquidation_bonus AS liquidator_fee_allocation

    -- Financial Statements
    , COALESCE(active_revenue.active_revenue, 0) AS active_revenue
    , COALESCE(aave_key_lending_metrics.reserve_factor_revenue, 0) + COALESCE(dao_trading_revenue.trading_fees, 0)
        + coalesce(liquidation_data.liquidation_fee, 0) AS passive_revenue -- GHO revenue is already captured in the reserve_factor_revenue
    , COALESCE(passive_revenue, 0) AS revenue
    , COALESCE(aave_ecosystem_incentives.ecosystem_incentives, 0) + COALESCE(safety_incentives.safety_incentives, 0) AS token_incentives
    , COALESCE(revenue, 0) - COALESCE(token_incentives, 0) AS earnings

    -- Buybacks
    , COALESCE(buybacks.buybacks, 0) AS buybacks
    , COALESCE(buybacks.buybacks_native, 0) AS buybacks_native

    -- Treasury Data
    , treasury.treasury AS treasury
    , treasury.own_token_treasury AS own_token_treasury
    , treasury.own_token_treasury_native AS own_token_treasury_native
    , treasury.net_treasury AS net_treasury

    -- Supply Data
    , issued_supply_metrics.max_supply_native
    , issued_supply_metrics.total_supply_native
    , issued_supply_metrics.outstanding_supply_native
    , issued_supply_metrics.circulating_supply_native

    -- Stablecoin Issuer Metrics
    , stablecoin_issuer_metrics.stablecoin_transfer_volume
    , stablecoin_issuer_metrics.stablecoin_txns
    , stablecoin_issuer_metrics.stablecoin_dau
    , stablecoin_issuer_metrics.stablecoin_mau
    , stablecoin_issuer_metrics.artemis_stablecoin_transfer_volume
    , stablecoin_issuer_metrics.artemis_stablecoin_txns
    , stablecoin_issuer_metrics.artemis_stablecoin_dau
    , stablecoin_issuer_metrics.artemis_stablecoin_mau
    , stablecoin_issuer_metrics.p2p_stablecoin_transfer_volume
    , stablecoin_issuer_metrics.p2p_stablecoin_txns
    , stablecoin_issuer_metrics.p2p_stablecoin_dau
    , stablecoin_issuer_metrics.p2p_stablecoin_mau
    , stablecoin_issuer_metrics.stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.p2p_stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.p2p_stablecoin_total_supply
    , stablecoin_issuer_metrics.stablecoin_total_supply

    -- Turnover Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Monthly Aave Accural Metrics
    , net_emissions_holder_revenue.token_holder_value_accrual
    , net_emissions_holder_revenue.net_emissions_to_holder_revenue

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aave_key_lending_metrics USING (date)
LEFT JOIN aave_flashloan_fees USING (date)
LEFT JOIN liquidation_data USING (date)
LEFT JOIN aave_ecosystem_incentives USING (date)
LEFT JOIN dao_trading_revenue USING (date)
LEFT JOIN safety_incentives USING (date)
LEFT JOIN gho_treasury_revenue USING (date)
LEFT JOIN treasury USING (date)
LEFT JOIN aave_token_holders USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN issued_supply_metrics USING (date)
LEFT JOIN active_revenue USING (date)
LEFT JOIN dau_txns USING (date)
LEFT JOIN buybacks USING (date)
LEFT JOIN net_emissions_holder_revenue using(date)
LEFT JOIN stablecoin_issuer_metrics using(date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
