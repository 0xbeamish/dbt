-- depends_on {{ ref('fact_solana_transactions_v2') }}
{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="SOLANA",
        database="solana",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

-- fact_solana_issuance_silver depends on {{ source('SOLANA_FLIPSIDE_GOV', 'fact_rewards_voting') }} and {{ source('SOLANA_FLIPSIDE_GOV', 'fact_rewards_staking') }} which appear to be
-- 2-3 days behind so hardcoding a longer lookback window here
{% set backfill_date = var("backfill_date", modules.datetime.date.today() - modules.datetime.timedelta(days=4)) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2020-03-16' AND date < TO_DATE(SYSDATE())  -- Solana mainnet beta genesis
    )
    , contract_data AS ({{ get_contract_metrics("solana") }})
    , stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("solana", backfill_date) }})
    , artemis_chain_tvl_data AS ({{ get_artemis_tvl_for_chain("solana") }})
    , github_data AS ({{ get_github_metrics("solana") }})
    , market_data AS ({{ get_coingecko_metrics("solana") }})
    , staking_data AS ({{ get_staking_metrics("solana") }})
    , issuance_data AS (
        SELECT date, chain, issuance
        FROM {{ ref("fact_solana_issuance_silver") }}
    )
    , nft_metrics AS ({{ get_nft_metrics("solana") }})
    , p2p_metrics AS ({{ get_p2p_metrics("solana") }})
    , rolling_metrics AS ({{ get_rolling_active_address_metrics("solana") }})
    , coinglass_etf_metrics AS (
        SELECT
            date,
            SUM(etf_flows) as etf_flows,
            SUM(etf_flows_native) as etf_flows_native,
            SUM(etf_aum) as etf_aum,
            SUM(etf_aum_native) as etf_aum_native
        FROM {{ ref("agg_coinglass_etf_metrics_by_ticker") }}
        WHERE asset = 'solana'
        GROUP BY date
    )
    , fundamental_usage AS (
        SELECT
            date,
            gas,
            gas_usd,
            median_txn_fee,
            base_fee_native,
            txns,
            dau,
            returning_users,
            new_users,
            vote_tx_fee_native
        FROM {{ ref('fact_solana_fundamental_data') }}
    )
    , solana_dex_volumes AS (
        SELECT date, daily_volume_usd AS dex_volumes
        FROM {{ ref("fact_solana_dex_volumes") }}
    )
    , jito_tips AS (
        SELECT
            day as date,
            tip_fees
        FROM {{ ref('fact_jito_dau_txns_fees') }}
    )
    , supply_data AS (
        SELECT date, total_supply,issued_supply, circulating_supply
        FROM {{ ref('fact_solana_supply_data') }}
    )
    , application_fees AS (
        SELECT
            DATE_TRUNC(DAY, date) AS date
            , SUM(COALESCE(fees, 0)) AS application_fees
        FROM {{ ref("ez_protocol_datahub_by_chain") }}
        WHERE chain = 'solana'
        -- excluding solana dex's to avoid double counting. It looks like these are included in dex_volumes above as dex_volumes defaults to the greater usd value of token_bought and token_sold
        -- this does not appear to be an issue for EVM based chains that rely on Dune dex.trades as that defaults to using the token_bought amount which is net of fees
            AND artemis_id NOT IN ('raydium', 'jupiter', 'saber', 'pumpfun')
        GROUP BY 1
    )
    , avg_tx_value as (
        select date, avg_tx_value
        from {{ ref("ez_solana_avg_tx_value") }}
    )
    , net_emissions_holder_revenue as (
        WITH monthly_supply AS (
            SELECT DISTINCT
                DATE_TRUNC(MONTH, date) AS date,
                FIRST_VALUE(circulating_supply) OVER (PARTITION BY DATE_TRUNC(MONTH, date) ORDER BY date) AS circulating_supply
            FROM supply_data
        )

        , holder_revenue AS (
            SELECT
                date
                , SUM(COALESCE(fundamental_usage.gas_usd, 0) + COALESCE(fundamental_usage.vote_tx_fee_native * market_data.price, 0) + COALESCE(jito_tips.tip_fees, 0))
                    OVER (ORDER BY date
                    ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
                ) AS trailing_30d_revenue
            FROM fundamental_usage
            LEFT JOIN jito_tips USING (date)
            LEFT JOIN market_data USING (date)
        )

        SELECT
            monthly_supply.date,
            (circulating_supply - LAG(circulating_supply) OVER (ORDER BY monthly_supply.date)) * market_data.price AS net_emissions,
            h.trailing_30d_revenue - ((circulating_supply - LAG(circulating_supply) OVER (ORDER BY monthly_supply.date)) * market_data.price) AS token_holder_value_accrual,
            net_emissions / NULLIF(h.trailing_30d_revenue, 0) AS net_emissions_to_holder_revenue
        FROM monthly_supply
        LEFT JOIN holder_revenue h USING (date)
        LEFT JOIN market_data USING (date)
    )

    , stablecoin_fees_data AS ({{ get_stablecoin_fees("solana") }})
    , protocol_datahub_data AS (
        SELECT
            date,
            sum(lending_deposits) as lending_deposits,
            sum(lending_loans) as lending_loans,
        FROM {{ ref("fact_protocol_datahub_by_chain_gold") }}
        WHERE chain = 'solana'
        GROUP BY 1
    )
    , rpv_data AS (
        WITH 
            b2b AS (
                SELECT date, SUM(amount) as amount
                FROM {{ ref('fact_solana_stablecoin_b2b_payments') }}
                WHERE 1=1 
                {% if is_incremental() %}
                    {% if var("backfill_date", none) %}
                        AND date >= DATE('{{ var("backfill_date") }}')
                    {% else %}
                        AND date >= (select max(date) from {{ this }})
                    {% endif %}
                {% endif %}
                GROUP BY 1
            ),
            p2p AS (
                SELECT date, SUM(amount) as amount
                FROM {{ ref('fact_solana_stablecoin_p2p_payments') }}
                WHERE 1=1 
                {% if is_incremental() %}
                    {% if var("backfill_date", none) %}
                        AND date >= DATE('{{ var("backfill_date") }}')
                    {% else %}
                        AND date >= (select max(date) from {{ this }})
                    {% endif %}
                {% endif %}
                GROUP BY 1
            ),
            card AS (
                SELECT date, SUM(amount) as amount
                FROM {{ ref('fact_solana_stablecoin_card_payments') }}
                WHERE 1=1 
                {% if is_incremental() %}
                    {% if var("backfill_date", none) %}
                        AND date >= DATE('{{ var("backfill_date") }}')
                    {% else %}
                        AND date >= (select max(date) from {{ this }})
                    {% endif %}
                {% endif %}
                GROUP BY 1
            )
        SELECT
            COALESCE(b2b.date, p2p.date, card.date) as date,
            COALESCE(b2b.amount, 0) + COALESCE(p2p.amount, 0) + COALESCE(card.amount, 0) as real_payment_volume
        FROM b2b
        FULL OUTER JOIN p2p USING (date)
        FULL OUTER JOIN card USING (date)
        where date is not null
    )

SELECT
    date_spine.date
    , 'solana' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_usage.dau
    , fundamental_usage.dau AS chain_dau
    , rolling_metrics.wau AS chain_wau
    , rolling_metrics.mau AS chain_mau
    , fundamental_usage.txns
    , fundamental_usage.txns AS chain_txns
    , artemis_chain_tvl_data.chain_tvl as tvl
    , artemis_chain_tvl_data.chain_tvl
    , fundamental_usage.returning_users
    , fundamental_usage.new_users
    , fundamental_usage.gas_usd / NULLIF(fundamental_usage.txns, 0) AS chain_avg_txn_fee
    , fundamental_usage.median_txn_fee AS chain_median_txn_fee
    , staking_data.total_staked_native
    , staking_data.total_staked_usd AS total_staked
    , nft_metrics.nft_trading_volume AS chain_nft_trading_volume
    , p2p_metrics.p2p_native_transfer_volume
    , p2p_metrics.p2p_token_transfer_volume
    , p2p_metrics.p2p_transfer_volume
    , COALESCE(solana_dex_volumes.dex_volumes, 0) + COALESCE(nft_metrics.nft_trading_volume, 0) + COALESCE(p2p_metrics.p2p_transfer_volume, 0) as settlement_volume
    , solana_dex_volumes.dex_volumes as chain_spot_volume -- For Solana we already adjust the volume in the base metric
    , solana_dex_volumes.dex_volumes as chain_spot_volume_adjusted
        -- Blockworks' REV
    , COALESCE(fundamental_usage.gas_usd, 0) + COALESCE(fundamental_usage.vote_tx_fee_native * market_data.price, 0) + COALESCE(jito_tips.tip_fees, 0) AS rev
        -- TEA
    , COALESCE(rev, 0) + COALESCE(settlement_volume, 0) + COALESCE(application_fees.application_fees, 0) as total_economic_activity

    -- Bespoke Metrics
    , avg.avg_tx_value AS average_transaction_value

    -- Fee Data
    , CASE
        WHEN (fundamental_usage.gas - fundamental_usage.base_fee_native) < 0.00001 THEN 0 ELSE (fundamental_usage.gas - fundamental_usage.base_fee_native)
    END AS priority_fees_native
    , COALESCE(fundamental_usage.gas, 0) + COALESCE(fundamental_usage.vote_tx_fee_native, 0) as fees_native
    , CASE
        WHEN (fundamental_usage.gas_usd - fundamental_usage.base_fee_native * market_data.price ) < 0.001 THEN 0 ELSE (fundamental_usage.gas_usd - fundamental_usage.base_fee_native * market_data.price )
    END AS priority_fees
    , jito_tips.tip_fees as tip_fees
    , fundamental_usage.base_fee_native * market_data.price AS base_fees
    , COALESCE(fundamental_usage.vote_tx_fee_native * market_data.price, 0) AS voting_fees
    , COALESCE(fundamental_usage.gas_usd, 0) + COALESCE(fundamental_usage.vote_tx_fee_native * market_data.price, 0) AS chain_fees
    , COALESCE(fundamental_usage.gas_usd, 0) + COALESCE(fundamental_usage.vote_tx_fee_native * market_data.price, 0) AS fees
    , IFF(fundamental_usage.date < '2025-02-13', fees * .5, ((COALESCE(fundamental_usage.base_fee_native, 0) * market_data.price  + COALESCE(fundamental_usage.vote_tx_fee_native, 0) * market_data.price) * .5) + priority_fees) as validator_fee_allocation
    , IFF(fundamental_usage.date < '2025-02-13', fees_native * .5, ((COALESCE(fundamental_usage.base_fee_native, 0) + COALESCE(fundamental_usage.vote_tx_fee_native, 0)) * .5) + priority_fees_native) as validator_fee_allocation_native
    , IFF(fundamental_usage.date < '2025-02-13', fees * .5, (COALESCE(fundamental_usage.base_fee_native, 0) * market_data.price  + COALESCE(fundamental_usage.vote_tx_fee_native, 0) * market_data.price) * .5) as burned_fee_allocation
    , IFF(fundamental_usage.date < '2025-02-13', fees_native * .5, (COALESCE(fundamental_usage.base_fee_native, 0) + COALESCE(fundamental_usage.vote_tx_fee_native, 0)) * .5) as burns_native

    -- Financial Statements
    , IFF(fundamental_usage.date < '2025-02-13', fees * .5, (COALESCE(fundamental_usage.base_fee_native, 0) * market_data.price  + COALESCE(fundamental_usage.vote_tx_fee_native, 0) * market_data.price) * .5) as passive_revenue
    , IFF(fundamental_usage.date < '2025-02-13', fees * .5, ((COALESCE(fundamental_usage.base_fee_native, 0) * market_data.price  + COALESCE(fundamental_usage.vote_tx_fee_native, 0) * market_data.price) * .5) + priority_fees) + COALESCE(jito_tips.tip_fees, 0) as active_revenue
    , nullif(coalesce(active_revenue, 0) + coalesce(passive_revenue, 0), 0) as revenue
    , issuance_data.issuance * market_data.price as token_incentives
    , coalesce(revenue, 0) - coalesce(token_incentives, 0) as earnings

    -- Developer Data
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Stablecoin Data
    , stablecoin_data.stablecoin_total_supply
    , stablecoin_data.stablecoin_txns
    , stablecoin_data.stablecoin_dau
    , stablecoin_data.stablecoin_transfer_volume
    , stablecoin_data.stablecoin_tokenholder_count
    , stablecoin_data.artemis_stablecoin_txns
    , stablecoin_data.artemis_stablecoin_dau
    , stablecoin_data.artemis_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_tokenholder_count
    , stablecoin_data.p2p_stablecoin_txns
    , stablecoin_data.p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume
    , rpv_data.real_payment_volume as real_payment_volume

    -- ETF Data (Coinglass API - issuer reported)
    , coinglass_etf_metrics.etf_flows
    , coinglass_etf_metrics.etf_flows_native
    , coinglass_etf_metrics.etf_aum
    , coinglass_etf_metrics.etf_aum_native
    , coinglass_etf_metrics.etf_aum / nullif(market_data.market_cap, 0) as etf_aum_to_mcap

    -- Supply Data
    , issuance_data.issuance AS gross_emissions_native
    , issuance_data.issuance * market_data.price AS gross_emissions
    , supply_data.total_supply as total_supply_native
    , supply_data.issued_supply as outstanding_supply_native
    , supply_data.circulating_supply as circulating_supply_native

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Net Emissions to Holder Revenue
    , net_emissions_holder_revenue.token_holder_value_accrual
    , net_emissions_holder_revenue.net_emissions_to_holder_revenue

    -- Stablecoin Fees
    , stablecoin_fees_data.stablecoin_fees
    , stablecoin_fees_data.stablecoin_fees_native
    , stablecoin_fees_data.avg_stablecoin_fees
    , stablecoin_fees_data.avg_stablecoin_fees_native
    , stablecoin_fees_data.median_stablecoin_fees
    , stablecoin_fees_data.median_stablecoin_fees_native

    -- Lending Data
    , protocol_datahub_data.lending_deposits as chain_lending_deposits
    , protocol_datahub_data.lending_loans as chain_lending_loans

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_usage USING (date)
LEFT JOIN artemis_chain_tvl_data USING (date)
LEFT JOIN stablecoin_data USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN github_data USING (date)
LEFT JOIN contract_data USING (date)
LEFT JOIN staking_data USING (date)
LEFT JOIN issuance_data USING (date)
LEFT JOIN nft_metrics USING (date)
LEFT JOIN p2p_metrics USING (date)
LEFT JOIN rolling_metrics USING (date)
LEFT JOIN coinglass_etf_metrics USING (date)
LEFT JOIN solana_dex_volumes USING (date)
LEFT JOIN jito_tips USING (date)
LEFT JOIN supply_data USING (date)
LEFT JOIN application_fees USING (date)
LEFT JOIN avg_tx_value avg USING (date)
LEFT JOIN net_emissions_holder_revenue USING (date)
LEFT JOIN stablecoin_fees_data USING (date)
LEFT JOIN protocol_datahub_data USING (date)
LEFT JOIN rpv_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
