{{
    config(
        materialized="table",
        snowflake_warehouse="DIMO",
        database="dimo",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- ez_dimo_metrics already has a date spine, so we don't need to create one here
select
    date
    , 'dimo' as artemis_id
    , 'polygon' as chain

    -- Market Metrics
    , price
    , market_cap
    , fdmc
    , token_volume

    -- Fee Metrics
    , fees

    -- Financial Metrics
    , token_incentives

    -- Supply Data
    , gross_emissions_native
    , airdrop_native
    , airdrop

    -- Other Metrics
    , token_turnover_circulating
    , token_turnover_fdv
from {{ ref("ez_dimo_metrics") }}