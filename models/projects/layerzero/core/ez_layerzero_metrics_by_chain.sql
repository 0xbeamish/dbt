{{
    config(
        materialized="table",
        snowflake_warehouse="LAYERZERO",
        database="layerzero",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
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

SELECT
    coalesce(f.date, d.date) as date
    , 'layerzero' as artemis_id
    , d.chain

    --Usage Data
    , d.dau as bridge_dau
    , d.dau as dau
    , d.txns as bridge_txns
    , d.txns as txns

    --Fee Data
    , f.fees as bridge_fees
    , f.fees as fees
    
FROM dau_txns d
LEFT JOIN  fees f using (date, chain)
WHERE coalesce(f.date, d.date) < to_date(sysdate())
