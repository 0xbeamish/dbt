{{
    config(
        materialized="table",
        snowflake_warehouse="AKASH",
        database="akash",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- ez_akash_metrics already has a date spine, so we don't need to create one here
SELECT
    date
    , 'akash' AS chain

    -- Fee Data
    , compute_fees
    , chain_fees
    , fees
    , validator_fee_allocation
    , treasury_fee_allocation
    , other_fee_allocation

    -- Financial Statements
    , revenue
    , earnings

    -- Supply Data
    , gross_emissions_native
    , premine_unlocks_native
    , burns_native
    , circulating_supply_native

    -- Bespoke Metrics
    , active_leases
    , active_providers
    , new_leases
FROM
    {{ ref("ez_akash_metrics") }}
