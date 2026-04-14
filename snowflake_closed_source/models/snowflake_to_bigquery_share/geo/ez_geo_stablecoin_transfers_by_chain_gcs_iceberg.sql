{{
    config(
        materialized="incremental",
        table_format="iceberg",
        incremental_predicates=["DBT_INTERNAL_DEST.DATE >= dateadd('day', -5, sysdate())"],
        partition_by=["date"],
        unique_key=["date", "chain", "tx_hash", "index"],
        database="ARTEMIS_ICEBERG",
        schema="GEO",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="EZ_GEO_STABLECOIN_TRANSFERS_BY_CHAIN_GCS",
        snowflake_warehouse="MEDIUM",
    )
}}
-- https://app.hex.tech/c46e17df-7be4-4ce4-ad87-cfae2edb1e6b/hex/0195fc41-da6c-7004-bcb8-7a4e3ab852c5/draft/logic?app_referrer=WORKSPACE_SEARCH
with all_vols as (
    select
        block_timestamp::TIMESTAMP_NTZ(6) as block_timestamp
        , date::DATE as date
        , 'solana' as chain
        , block_number
        , tx_hash
        , index
        , from_address
        , to_address
        , is_mint
        , is_burn
        , amount
        , inflow
        , transfer_volume
        , contract_address
        , symbol
        , qm.city as sending_city
        , qmm.city as receiving_city
        , qm.country as sending_country
        , qmm.country as receiving_country
        , qm.subregion as sending_subregion
        , qmm.subregion as receiving_subregion
        , qm.region as sending_region
        , qmm.region as receiving_region
    from pc_dbt_db.prod.fact_solana_stablecoin_transfers st
    inner join pc_dbt_db.prod.dim_quicknode_model qm on st.from_address = qm.address
    inner join pc_dbt_db.prod.dim_quicknode_model qmm on st.to_address = qmm.address
    where date(block_timestamp) > '2024-01-01'
    {% if is_incremental() %}
        AND DATE::DATE > (SELECT dateadd('day', -3, MAX(DATE)) FROM {{ this }})
    {% endif %}

    union all

    select
        block_timestamp::TIMESTAMP_NTZ(6) as block_timestamp
        , date::DATE as date
        , 'ethereum' as chain
        , block_number
        , tx_hash
        , index
        , from_address
        , to_address
        , is_mint
        , is_burn
        , amount
        , inflow
        , transfer_volume
        , contract_address
        , symbol
        , qm.city as sending_city
        , qmm.city as receiving_city
        , qm.country as sending_country
        , qmm.country as receiving_country
        , qm.subregion as sending_subregion
        , qmm.subregion as receiving_subregion
        , qm.region as sending_region
        , qmm.region as receiving_region
    from pc_dbt_db.prod.fact_ethereum_stablecoin_transfers st
    inner join pc_dbt_db.prod.dim_quicknode_model qm on st.from_address = qm.address
    inner join pc_dbt_db.prod.dim_quicknode_model qmm on st.to_address = qmm.address
    where date(block_timestamp) > '2024-01-01'
    {% if is_incremental() %}
        AND DATE::DATE > (SELECT dateadd('day', -3, MAX(DATE)) FROM {{ this }})
    {% endif %}

)
select
    *
from all_vols
where receiving_city <> sending_city
qualify row_number() over (
    partition by date, chain, tx_hash, index
    order by
        case when sending_city = 'unknown' then 1 else 0 end,
        sending_city
) = 1
