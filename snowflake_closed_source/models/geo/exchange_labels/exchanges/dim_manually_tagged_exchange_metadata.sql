{{ config(materialized="table", snowflake_warehouse="EXCHANGE_LABELS") }}


with
    evm_tagged_addresses as (
        select
            address, chains.chain, exchange_id, deposit_wallet, withdraw_wallet, country
        from
            (
                values
                    (
                        '0x51836a753e344257b361519e948ffcaf5fb8d521',
                        'indodax',
                        'false',
                        'true',
                        'indonesia'
                    ),
                    (
                        '0x90da1773dbf9fee15486fbb0b8533c85ab34ecee',
                        'coins_ph',
                        'false',
                        'true',
                        'philippines'
                    ),
                    (
                        '0x316aa24356c5d2d6c2eb955cd4d459c47b57bcaa',
                        'coincheck',
                        'false',
                        'true',
                        'japan'
                    ),
                    (
                        '0xb8ba36e591facee901ffd3d5d82df491551ad7ef',
                        'mercado_bitcoin',
                        'false',
                        'true',
                        'brazil'
                    ),
                    (
                        '0x74dec05e5b894b0efec69cdf6316971802a2f9a1',
                        'bitpanda',
                        'false',
                        'true',
                        'brazil'
                    ),
                    (
                        '0x0e293a9e57d22f6ec575b376e3e3bd8e642fd5fc',
                        'wazirx',
                        'false',
                        'true',
                        'india'
                    ),
                    (
                        '0x27fd43babfbe83a81d14665b1a6fb8030a60c9b4',
                        'wazirx',
                        'false',
                        'true',
                        'india'
                    ),
                    (
                        '0xcdef28fe85ab08a6632c97fd90534666c1ae96a3',
                        'wazirx',
                        'false',
                        'true',
                        'india'
                    ),
                    (
                        '0x1b9509aeb1fbb605868d21caf2eeb6ac8351264d',
                        'wazirx',
                        'false',
                        'true',
                        'india'
                    ),
                    (
                        '0x618ffd1cdabee36ce5992a857cc7463f21272bd7',
                        'wazirx',
                        'false',
                        'true',
                        'india'
                    ),
                    (
                        '0x94de6fbc9c62172bcef52ca3f07452f0a0f1bd99',
                        'upbit',
                        'false',
                        'true',
                        'south_korea'
                    ),
                    (
                        '0x58b704065b7aff3ed351052f8560019e05925023',
                        'bitso',
                        'false',
                        'true',
                        'mexico'
                    ),
                    (
                        '0xa01aa2196724a39290f465b3925e5dcafe7f2256',
                        'bitso',
                        'false',
                        'true',
                        'mexico'
                    ),
                    (
                        '0x29d5527caa78f1946a409fa6acaf14a0a4a0274b',
                        'bitso',
                        'false',
                        'true',
                        'mexico'
                    ),
                    (
                        '0xd4bddf5e3d0435d7a6214a0b949c7bb58621f37c',
                        'coinhako',
                        'false',
                        'true',
                        'singapore'
                    )
            ) as t(address, exchange_id, deposit_wallet, withdraw_wallet, country)
        left join {{ ref("dim_evm_chains") }} chains
    ),
    non_evm_tagged_addresses as (
        select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
        from
            (
                values
                    (
                        'TJEw7U8a4Asoh83EoB5Pk5YyfTadVZbb8h',
                        'tron',
                        'paribu',
                        'false',
                        'true',
                        'türkiye'
                    )
            ) as t(
                address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
            )
    )

select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
from evm_tagged_addresses

union all

select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
from non_evm_tagged_addresses
