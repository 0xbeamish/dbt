{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'UNISWAP_SM'
    )
}}

with unioned_tvl as (
{{
    dbt_utils.union_relations(
        relations = [
            ref('fact_uniswap_v4_arbitrum_tvl_by_token'),
            ref('fact_uniswap_v4_avalanche_tvl_by_token'),
            ref('fact_uniswap_v4_base_tvl_by_token'),
            ref('fact_uniswap_v4_bsc_tvl_by_token'),
            ref('fact_uniswap_v4_ethereum_tvl_by_token'),
            ref('fact_uniswap_v4_monad_tvl_by_token'),
            ref('fact_uniswap_v4_optimism_tvl_by_token'),
            ref('fact_uniswap_v4_polygon_tvl_by_token'),
        ]
    )
}}
)

select * from unioned_tvl
// blacklist
where token NOT IN (
    '0xfca95aeb5bf44ae355806a5ad14659c940dc6bf7',
    '0x96a0cc3c0sfc5d07818e763e1b25bc78ab4170d1b',
    '0xfe20c1b85aba875ea8cecac8200bf86971968f3a',
    '0xfe0c0b15798b8c9107cd4aa556a87eb031263e8b',
    '0x50e139ffa6bbd52d5a5354bacb5e0c94d48d12b3',
    '0xb008bdcf9cdff9da684a190941dc3dca8c2cdd44',
    '0x4e65fe4dba92790696d040ac24aa414708f5c0ab',
    '0x4674e00926f0bef552ba53b20b0dec79b32d96e3',
    '0x8a972ed397bed7c0cbc84cc3efbc760bb07f80bb',
    '0x43ef5494ac2fc8d1a6f5e838a02cb32b1941fda6',
    '0xa0af324cc24ad0060bce52de359affd6decb5cf2',
    '0x3c7ede4372ca768c0fcb4eb78113cfec71e34fd0',
    '0xf5967b4a40be5d721f06a9e8165dd11f521f37ea',
    '0x6e281f90c6d1b5e5a01fb6f14c428aff69c04c3f',
    '0xacf5a368ec5bb9e804c8ac0b508daa5a21c92e13',
    '0xe6df05ce8c8301223373cf5b969afcb1498c5528',
    '0x3e4ffeb394b371aaaa0998488046ca19d870d9ba',
    '0x560363bda52bc6a44ca6c8c9b4a5fadbda32fa60',
    '0xf211b655431c10e72c1caeae37688ae9f7f7a549',
    '0x37d299d9900209c3566254cfe59bfe6ff8f8c295',
    '0x05f226755b11cb3666340551ebbaa615cdfefdd6'
)
and ((chain = 'ethereum' AND tvl < 500000000) OR tvl < 50000000)

