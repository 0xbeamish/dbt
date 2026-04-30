{{
    config(
        materialized="table",
        snowflake_warehouse='BSC_TVL_WH'
    )
}}

-- Extracts Avalon Labs contract addresses for TVL calculation
-- Includes lending pools, USDa CDP vaults, and treasury contracts across all chains
-- Must conform to dim_global_labeled_addresses required columns:
-- address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

with avalon_contracts as (
    -- Ethereum vault/pool contracts (based on DefiLlama adapters)
    select
        '0x3f390dD6EF69f68f9877aACC086856a200808693' as address,
        'Avalon USDa Pool V2' as name,
        'avalon_labs' as artemis_application_id,
        'ethereum' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type

    union all

    select
        '0x02feDCff97942fe28e8936Cdc3D7A480fdD248f0' as address,
        'Avalon CeDeFi Pool Manager' as name,
        'avalon_labs' as artemis_application_id,
        'ethereum' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type

    union all

    select
        '0x5A79311083dC82aBc2DE1E5639673C876cc6757e' as address,
        'Avalon USDa Minter Treasury' as name,
        'avalon_labs' as artemis_application_id,
        'ethereum' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type

    union all

    select
        '0xfabb0fDca4348d5A40EB1BB74AEa86A1C4eAd7E2' as address,
        'Avalon Solv Pool (Ethereum)' as name,
        'avalon_labs' as artemis_application_id,
        'ethereum' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type

    -- BSC vault/pool contracts
    union all

    select
        '0xC757E47d6bC20FEab54e16F2939F51Aa4826deF7' as address,
        'Avalon USDa Pool V2 (BSC)' as name,
        'avalon_labs' as artemis_application_id,
        'bsc' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type

    union all

    select
        '0x672b19DdA450120C505214D149Ee7F7B6DEd8C39' as address,
        'Avalon Solv Pool (BSC)' as name,
        'avalon_labs' as artemis_application_id,
        'bsc' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type

    union all

    select
        '0x58c937fa2D147117dB43d187f9411151edfFf03c' as address,
        'Avalon pumpBTC Pool (BSC)' as name,
        'avalon_labs' as artemis_application_id,
        'bsc' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type

    -- Mantle contracts
    union all

    select
        '0x8f778806CBea29F0f64BA6A4B7724BCD5EEd543E' as address,
        'Avalon USDa Pool (Mantle)' as name,
        'avalon_labs' as artemis_application_id,
        'mantle' as chain,
        false as is_token,
        null as is_fungible,
        'lending_pool' as type
)

select
    lower(address) as address,
    name,
    artemis_application_id,
    chain,
    is_token,
    is_fungible,
    type,
    current_timestamp() as last_updated
from avalon_contracts
where address is not null
  and address != '0x0000000000000000000000000000000000000000'
