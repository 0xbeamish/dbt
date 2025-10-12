{{
    config(
        materialized="incremental",
        snowflake_warehouse="EDGEX",
        unique_key=["block_timestamp", "source_chain", "destination_chain", "address", "types"]
    )
}}

with edgex_x_transfers as (
SELECT
    BLOCK_TIMESTAMP,
    CASE
        WHEN LOWER(TO_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN 'ethereum'
        WHEN LOWER(FROM_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN 'edgex'
    END AS source_chain,
    CASE
        WHEN LOWER(TO_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN 'edgex'
        WHEN LOWER(FROM_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN 'ethereum'
    END AS destination_chain,
    CASE
        WHEN LOWER(TO_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN 'Deposit'
        WHEN LOWER(FROM_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN 'Withdraw'
    END AS types,
    CASE
        WHEN LOWER(TO_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN FROM_ADDRESS
        ELSE TO_ADDRESS
    END AS address,
    CASE
        WHEN LOWER(TO_ADDRESS) IN (
        LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
        LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
        LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
        LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
        ) THEN CAST(AMOUNT AS FLOAT)
        ELSE -CAST(AMOUNT AS FLOAT)
    END AS amount,
    CAST(AMOUNT AS FLOAT) as amount_usd
FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
WHERE LOWER(CONTRACT_ADDRESS) = LOWER('0xdAC17F958D2ee523a2206206994597C13D831ec7')
AND (
    LOWER(TO_ADDRESS) IN (
    LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
    LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
    LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
    LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
    )
    OR LOWER(FROM_ADDRESS) IN (
    LOWER('0xc0a1a1e4af873e9a37a0cac37f3ab81152432cc5'),
    LOWER('0xfAaE2946e846133af314d1Df13684c89fA7d83DD'),
    LOWER('0x74B97d2097D64b4D2A3317d4Bda2dAb88B80e7ab'),
    LOWER('0xd22faE190736eFFc8ceB3d8845a5D33ae7805392')
    )
)
 
{% if is_incremental() %}
    AND BLOCK_TIMESTAMP > (select dateadd('day', -3, max(BLOCK_TIMESTAMP)) from {{ this }})
{% endif %}

UNION ALL

SELECT
    BLOCK_TIMESTAMP,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN 'bsc'
        WHEN LOWER(FROM_ADDRESS) = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN 'edgex'
    END AS source_chain,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN 'edgex'
        WHEN LOWER(FROM_ADDRESS) = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN 'bsc'
    END AS destination_chain,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN 'Deposit'
        WHEN LOWER(FROM_ADDRESS) = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN 'Withdraw'
    END AS types,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN FROM_ADDRESS
        ELSE TO_ADDRESS
    END AS address,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740') THEN CAST(AMOUNT AS FLOAT)
        ELSE -CAST(AMOUNT AS FLOAT)
    END AS amount,
    CAST(AMOUNT AS FLOAT) as amount_usd
    FROM {{ source("BSC_FLIPSIDE", "ez_token_transfers") }}
    WHERE LOWER(CONTRACT_ADDRESS) = LOWER('0x55d398326f99059fF775485246999027B3197955')
    AND (
        LOWER(TO_ADDRESS)   = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740')
        OR LOWER(FROM_ADDRESS) = LOWER('0x0520b0a951658db92b8a2dd9f146bb8223638740')
    )
     
    {% if is_incremental() %}
        AND BLOCK_TIMESTAMP > (select dateadd('day', -3, max(BLOCK_TIMESTAMP)) from {{ this }})
    {% endif %}


UNION ALL

SELECT
    BLOCK_TIMESTAMP,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN 'arbritrum'
        WHEN LOWER(FROM_ADDRESS) = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN 'edgex'
    END AS source_chain,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN 'edgex'
        WHEN LOWER(FROM_ADDRESS) = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN 'arbritrum'
    END AS destination_chain,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN 'Deposit'
        WHEN LOWER(FROM_ADDRESS) = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN 'Withdraw'
    END AS types,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN FROM_ADDRESS
        ELSE TO_ADDRESS
    END AS address,
    CASE
        WHEN LOWER(TO_ADDRESS)   = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41') THEN CAST(AMOUNT AS FLOAT)
        ELSE -CAST(AMOUNT AS FLOAT)
    END AS amount,
    CAST(AMOUNT AS FLOAT) as amount_usd
    FROM {{ source("ARBITRUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE LOWER(CONTRACT_ADDRESS) = LOWER('0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9')
    AND (
        LOWER(TO_ADDRESS)   = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41')
        OR LOWER(FROM_ADDRESS) = LOWER('0xceeed84620e5eb9ab1d6dfc316867d2cda332e41')
    )
    
    {% if is_incremental() %}
        AND BLOCK_TIMESTAMP > (select dateadd('day', -3, max(BLOCK_TIMESTAMP)) from {{ this }})
    {% endif %}
)
SELECT
    BLOCK_TIMESTAMP,
    source_chain,
    destination_chain,
    types,
    address,
    max_by(amount, BLOCK_TIMESTAMP) as amount,
    max_by(amount_usd, BLOCK_TIMESTAMP) as amount_usd
FROM edgex_x_transfers
GROUP BY BLOCK_TIMESTAMP, source_chain, destination_chain, address, types
