{% macro stablecoin_transfers_iceberg(chain) %}
    select
        block_timestamp::TIMESTAMP_NTZ(6) as block_timestamp
        , date::DATE as date
        , '{{ chain }}' as chain
        , block_number
        , tx_hash::string as tx_hash
        {% if chain in ('solana') %}
            , index::string as index
        {% else %}
        , index::int as index
        {% endif %}
        , from_address::string as from_address
        , to_address::string as to_address
        , is_mint::boolean as is_mint
        , is_burn::boolean as is_burn
        {% if chain in ('ethereum', 'tron') %}
            , is_bridge_burn::boolean as is_bridge_burn
            , is_bridge_mint::boolean as is_bridge_mint
        {% endif %}
        , amount
        , inflow
        , transfer_volume
        , contract_address
        {% if chain in ('solana') %}
            , symbol::string as symbol
        {% else %}
        , symbol
        {% endif %}
        , created_on::TIMESTAMP_NTZ(6) as created_on
        , modified_on::TIMESTAMP_NTZ(6) as modified_on
    from pc_dbt_db.prod.fact_{{ chain }}_stablecoin_transfers st
    {% if is_incremental() %}
        where block_timestamp >= (
            select dateadd('day', -3, max(block_timestamp))
            from {{ this }}
        )
    {% endif %}
{% endmacro %}
