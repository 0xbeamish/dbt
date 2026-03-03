{{
    config(
        materialized='incremental',
        unique_key=['date', 'chain'],
        incremental_strategy='merge',
        snowflake_warehouse='FLUID',
    )
}}

/*
    Fluid DEX Lite Revenue

    Gas-optimized single-contract DEX where 100% of swap fees go to treasury
    (no LP split). Ethereum only, live since 2025-08-10.

    Instead of RPC extraction, this model reads LogSwap events directly from
    Flipside's ez_decoded_event_logs and decodes the bit-packed fields in SQL.

    LogSwap(uint256 swapData, uint256 dexVariables) at contract:
        0xbbcb91440523216e2b87052a99f69c604a7b6e00

    Bit-packed layout:
        swapData (word 1, data positions 3-66):
            bits 0-63:    dexId
            bit 64:       swap0to1 (direction flag)
            bits 65-124:  amountIn (60 bits, 9-decimal normalized)
            bits 125-184: amountOut (60 bits, 9-decimal normalized)

        dexVariables (word 2, data positions 67-130):
            bits 0-12:    fee (parts per million)
            bits 126-130: token0 decimals
            bits 131-135: token1 decimals

    Fee math:
        fee_amount_usd = amountIn_normalized * fee / 1e15 * price
        (token decimals cancel out in the conversion)

    All fees are protocol revenue (100% treasury).
*/

with prices as (
    {{ get_multiple_coingecko_price_with_latest('ethereum') }}
)

-- DEX Lite pool token mapping (from on-chain DexLiteResolver at 0x26b696D0dfDAB6c894Aa9a6575fCD07BB25BbD2C)
-- dexId = bytes8(keccak256(abi.encode((token0, token1, salt)))) cast to uint64
, pool_tokens as (
    select * from (values
        (7913212743743732664, '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48', '0xdac17f958d2ee523a2206206994597c13d831ec7'),
        (9752202600962657261, '0x4c9edd5852cd905f086c759e8383e09bff1e68b3', '0xdac17f958d2ee523a2206206994597c13d831ec7')
    ) as t(dex_id, token0, token1)
)

, raw_events as (
    select
        block_timestamp::date as date,
        tx_hash,
        event_index,
        data
    from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    where contract_address = '0xbbcb91440523216e2b87052a99f69c604a7b6e00'
    and event_name = 'LogSwap'
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% else %}
        and block_timestamp >= '2025-08-01'
    {% endif %}
)

/*
    Decode bit-packed fields from hex data.

    data layout: '0x' + [64 hex chars: swapData] + [64 hex chars: dexVariables]
    Positions:  1-2    3-66                        67-130

    To extract bits from a 256-bit word stored as 64 hex chars:
      - bits 0-63  → last 16 hex chars of the word
      - bits 64-127 → second-to-last 16 hex chars

    extract_bits(value, start, length) = MOD(FLOOR(value / POW(2, start)), POW(2, length))
*/
, decoded as (
    select
        date,
        tx_hash,
        event_index,

        -- dexId: bits 0-63 of swapData (last 16 hex chars of word 1 → data positions 51-66)
        PC_DBT_DB.PROD.hex_to_int('0x' || substr(data, 51, 16))::number as dex_id,

        -- swap0to1 + amountIn chunk: bits 64-127 of swapData (data positions 35-50)
        PC_DBT_DB.PROD.hex_to_int('0x' || substr(data, 35, 16))::number as swap_chunk,

        -- fee: bits 0-12 of dexVariables (last 4 hex chars of word 2 → data positions 127-130)
        mod(
            PC_DBT_DB.PROD.hex_to_int('0x' || substr(data, 127, 4))::number,
            8192  -- 2^13
        ) as fee
    from raw_events
)

, swaps as (
    select
        d.date,
        d.tx_hash,
        d.event_index,
        d.dex_id,
        d.fee,

        -- swap0to1: bit 64 = bit 0 of swap_chunk
        mod(d.swap_chunk, 2) as swap0to1,

        -- amountIn_normalized: bits 65-124 = bits 1-60 of swap_chunk (60 bits)
        mod(floor(d.swap_chunk / 2), pow(2, 60)::number) as amount_in_normalized,

        -- Determine input token based on swap direction
        case
            when mod(d.swap_chunk, 2) = 1 then pt.token0
            else pt.token1
        end as token_in
    from decoded d
    left join pool_tokens pt
        on d.dex_id = pt.dex_id
    -- Filter out unknown pools and suspiciously high fees (> 1% = 10000 ppm)
    where d.fee <= 10000
    and pt.dex_id is not null
)

, priced_swaps as (
    select
        s.date,
        s.tx_hash,
        s.event_index,
        s.dex_id,
        s.fee,
        s.amount_in_normalized,
        -- fee_amount_usd = amountIn_normalized * fee / 1e15 * price
        -- (9-decimal normalization * 1e6 PPM denominator = 1e15 total divisor)
        s.amount_in_normalized * s.fee / 1e15 * coalesce(pr.price, 0) as fee_amount_usd
    from swaps s
    left join prices pr
        on s.date = pr.date
        and lower(s.token_in) = lower(pr.contract_address)
)

select
    date,
    'ethereum' as chain,
    sum(fee_amount_usd) as dex_lite_revenue_usd,
    count(*) as dex_lite_txns
from priced_swaps
group by 1
