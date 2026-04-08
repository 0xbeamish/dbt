{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRIA",
        incremental_strategy="merge",
        unique_key=["proxy_address", "chain"],
    )
}}

-- ============================================================================
-- Tria Card Proxy Wallets
-- ============================================================================
-- Identifies wallet addresses created by Tria's factory contract across all
-- supported EVM chains. The factory emits a proxy creation event with the
-- proxy address in topic1.
--
-- Factory contract: 0x273b44182b21c59d4EbcDd040170FC5bBE649Dde (same on all chains)
-- Event topic0: 0xe8c9b704aa7ddaf24228b00c2843483e2b2e0f6f44446d1e44b8dea5a3348b00
--
-- topic1 is a 32-byte hex value with the address zero-padded on the left.
-- We extract the last 40 hex chars (20 bytes) to get the address, prefixed with 0x.
--
-- Without this proxy filter, the settlement address receives non-Tria traffic
-- that inflates volumes significantly.
-- ============================================================================

-- Polygon
select distinct
    lower('0x' || right(topics[1]::string, 40)) as proxy_address,
    'polygon' as chain,
    block_timestamp::date as created_date
from {{ source('POLYGON_FLIPSIDE', 'fact_event_logs') }}
where
    contract_address = lower('0x273b44182b21c59d4EbcDd040170FC5bBE649Dde')
    and topics[0]::string = '0xe8c9b704aa7ddaf24228b00c2843483e2b2e0f6f44446d1e44b8dea5a3348b00'
    and block_timestamp >= date('2025-06-01')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(created_date)) from {{ this }})
    {% endif %}

union all

-- Base
select distinct
    lower('0x' || right(topics[1]::string, 40)) as proxy_address,
    'base' as chain,
    block_timestamp::date as created_date
from {{ source('BASE_FLIPSIDE', 'fact_event_logs') }}
where
    contract_address = lower('0x273b44182b21c59d4EbcDd040170FC5bBE649Dde')
    and topics[0]::string = '0xe8c9b704aa7ddaf24228b00c2843483e2b2e0f6f44446d1e44b8dea5a3348b00'
    and block_timestamp >= date('2025-06-01')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(created_date)) from {{ this }})
    {% endif %}

union all

-- Arbitrum
select distinct
    lower('0x' || right(topics[1]::string, 40)) as proxy_address,
    'arbitrum' as chain,
    block_timestamp::date as created_date
from {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
where
    contract_address = lower('0x273b44182b21c59d4EbcDd040170FC5bBE649Dde')
    and topics[0]::string = '0xe8c9b704aa7ddaf24228b00c2843483e2b2e0f6f44446d1e44b8dea5a3348b00'
    and block_timestamp >= date('2025-06-01')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(created_date)) from {{ this }})
    {% endif %}

union all

-- Optimism
select distinct
    lower('0x' || right(topics[1]::string, 40)) as proxy_address,
    'optimism' as chain,
    block_timestamp::date as created_date
from {{ source('OPTIMISM_FLIPSIDE', 'fact_event_logs') }}
where
    contract_address = lower('0x273b44182b21c59d4EbcDd040170FC5bBE649Dde')
    and topics[0]::string = '0xe8c9b704aa7ddaf24228b00c2843483e2b2e0f6f44446d1e44b8dea5a3348b00'
    and block_timestamp >= date('2025-06-01')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(created_date)) from {{ this }})
    {% endif %}
