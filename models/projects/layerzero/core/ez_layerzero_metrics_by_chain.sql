{{
    config(
        materialized="table",
        snowflake_warehouse="LAYERZERO",
        database="layerzero",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with fees as (
    SELECT
        date,
        chain,
        fees
    FROM {{ ref('fact_layerzero_fees_by_chain') }}
)
, dau_txns as (
    SELECT
        date,
        chain,
        dau,
        txns
    FROM {{ ref('fact_layerzero_dau_txns_by_chain') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'fees',
            'dau_txns'
        ],
        column_name='chain'
    ) }}
)

SELECT
    date_spine.date
    , 'layerzero' as artemis_id
    , date_spine.chain

    --Usage Data
    , dau_txns.dau as bridge_dau
    , dau_txns.dau as dau
    , dau_txns.txns as bridge_txns
    , dau_txns.txns as txns

    --Fee Data
    , fees.fees as bridge_fees
    , fees.fees as fees
    
FROM date_spine
LEFT JOIN dau_txns using (date, chain)
LEFT JOIN fees using (date, chain)
