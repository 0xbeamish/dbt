{{ config(
    materialized="table",
    snowflake_warehouse='COMMON'
) }}

SELECT 
    date,
    dh.artemis_id,
    dh.chain,
    cat."VALUES" as sectors,
    dau::number as dau,
    txns::number as txns,
    spot_volume::number as spot_volume,
    perp_volume::number as perp_volume,
    aggregator_volume::number as aggregator_volume,
    fees::number as fees,
    revenue::number as revenue,
    tvl::number as tvl,
    lending_loans::number as lending_loans,
    lending_deposits::number as lending_deposits,
    price::float as price,
    market_cap::number as market_cap,
    fdmc::number as fdmc,
    token_volume::number as token_volume
FROM {{ source('PC_DBT_DB', 'fact_datahub_metrics_by_chain_silver') }} dh
LEFT JOIN {{ source('POSTGRES_REPLICATED', 'core_asset') }} ca ON REPLACE(ca.artemis_id, '-', '_') = dh.artemis_id 
LEFT JOIN {{ source('POSTGRES_REPLICATED', 'core_assettag') }} cat on cat.asset_id = ca.id AND cat."KEY" = 'groups'