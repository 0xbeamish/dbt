-- IMPORTANT: if you are adding a new protocol here, please make sure the value/s in the artemis_application_id column exists in dim_all_apps_gold!!!
-- If it doesn't exist, please create a new app on the Onchain Explorer for this protocol!
-- If confused, please reach out to Horace.
{{
    config( 
        materialized="table",
        snowflake_warehouse='LABELING'
    )
}}

-- Unioned tables require columns: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated
with unioned_labels as (
    {{ dbt_utils.union_relations(
        relations=[
                ref("fact_jitosol_stake_accounts"),
                ref("dim_nodeops_tagged_addresses"),
                ref("fact_orca_treasury_accounts"),
                ref("fact_maple_treasury_accounts"),
                ref("fact_jupitersol_stake_accounts"),
                ref("fact_meteora_lbpair_pools"),
                ref("fact_meteora_lbpair_vaults"),
                ref("fact_trader_joe_v2_lbpair_pools"),
                ref("fact_marginfi_lending_tvl_tags"),
                ref("fact_avalon_addresses"),
                ref("fact_maker_tvl_addresses"), 
                ref("fact_orca_tvl_addresses"),
                ref("fact_pancakeswap_masterchef_v3_arbitrum"),
                ref("fact_pancakeswap_masterchef_v3_base"),
                ref("fact_pancakeswap_masterchef_v3_bsc"),
                ref("fact_pancakeswap_masterchef_v3_ethereum"),
                ref("fact_pancakeswap_ve_address"), 
                ref("fact_maple_migration_account"),
                ref("fact_polygon_migration_contract"),
                ref("fact_kamino_lending_pools"),
                ref("fact_maple_treasury_accounts"),
                ref("fact_drift_trade_pools"),
                ref("fact_pumpfun_amm_pools"),
                ref("fact_pumpfun_treasury_accounts"),
                ref("fact_metaplex_treasury_accounts"),
                ref("fact_driftsol_stake_accounts"),
                ref("fact_marinadesol_stake_accounts"),
                ref("fact_raydium_cpmm_pool_tags"),
                ref("fact_raydium_amm_pool_tags"),
                ref("fact_raydium_clmm_pool_tags"),
                ref("fact_raydium_program_addresses"),
                ref("fact_ethena_reserve_contract"),
                ref("fact_myx_foundation_wallets"),
                ref("fact_etherfi_treasury_addresses"),
                ref("fact_world_liberty_financial_foundation_wallets"),
                ref("fact_world_liberty_financial_vesting_wallet"),
                ref("dim_thesandbox_treasury_insider_addresses"),
                ref("dim_morpho_treasury_addresses"),
                ref("fact_lista_cdp_vault_addresses"),
                ref("dim_avantis_tvl_addresses"),
                ref("fact_jupiter_perps_pool_addresses"),
                ref("fact_nado_addresses"),
                ref("fact_solend_addresses"),
                ref("fact_tulip_addresses"),
                ref("fact_sun_v3_pool_addresses"),
                ref("dim_juststable_address"),
                ref("fact_uniswap_v4_monad_addresses"),
                ref("fact_curvance_monad_addresses"),
                ref("fact_gearbox_monad_addresses"),
                ref("fact_morpho_monad_addresses"),
                ref("fact_neverland_monad_addresses"),
                ref("fact_euler_monad_addresses"),
                ref("fact_curve_monad_addresses"),
                ref("fact_velodrome_optimism_addresses"),
                ref("fact_derive_optimism_addresses"),
                ref("fact_fluid_treasury_addresses"),
                ref("fact_euler_treasury_addresses")
            ]
        )
    }}
)


select * EXCLUDE(_dbt_source_relation)
from unioned_labels
qualify row_number() over (partition by address, chain order by last_updated desc) = 1
