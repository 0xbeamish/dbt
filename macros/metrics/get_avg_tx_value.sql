{% macro get_avg_tx_value(chain) %}

with
    {% if chain == "avalanche" %}
        prices as ({{ get_coingecko_price_with_latest("avalanche-2") }}),
    {% elif chain == "polygon" %}
        prices as ({{ get_coingecko_price_with_latest("polygon-ecosystem-token") }}),
    {% elif chain == "tron" %}
        prices as ({{ get_coingecko_price_with_latest("tron") }}),
    {% elif chain == "solana" %}
        prices as ({{ get_coingecko_price_with_latest("solana") }}),
    {% elif chain == "near" %}
        prices as ({{ get_coingecko_price_with_latest("near") }}),
    {% else %}
        prices as ({{ get_coingecko_price_with_latest("ethereum") }}),
    {% endif %}

native_transfers as (
    {% if chain == "solana" %}
        WITH transfers as (
            select
                t2.block_timestamp,
                t1.block_id as block_number,
                t1.tx_id as tx_hash,
                t1.index,
                t1.tx_from as from_address,
                t1.tx_to as to_address,
                t1.amount
            from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} t1
            inner join {{ source('SOLANA_FLIPSIDE', 'fact_blocks') }} t2 using(block_id)
            where mint = 'So11111111111111111111111111111111111111112'
                and t1.tx_from != t1.tx_to
                and lower(t1.tx_from) != lower('1nc1nerator11111111111111111111111111111111') -- Burn address of solana
                and lower(t1.tx_to) != lower('1nc1nerator11111111111111111111111111111111')
                {% if is_incremental() %}
                    and block_timestamp >= (
                        select dateadd('day', -3, max(this.date))
                        from {{ this }} as this
                    )
                {% endif %}
        )
    {% elif chain == "near" %}
        WITH transfers as (
            select
                block_timestamp,
                block_id as block_number,
                tx_hash,
                ez_token_transfers_id as index,
                from_address,
                to_address,
                amount_raw_precise / 1E24 as amount
            from {{ source('NEAR_FLIPSIDE', 'ez_token_transfers') }} t1
            where from_address != to_address and transfer_type = 'native'
                and from_address is not null and to_address is not null
                {% if is_incremental() %}
                    and block_timestamp >= (
                        select dateadd('day', -3, max(this.date))
                        from {{ this }} as this
                    )
                {% endif %}
        )
    {% else %}
        WITH transfers as (
            {% if chain == "tron" %}
                select
                    block_timestamp,
                    block_number,
                    transaction_hash as tx_hash,
                    unique_id as index,
                    from_address,
                    to_address,
                    amount
                from tron_allium.assets.trx_token_transfers t1
                where to_address != from_address
                    and lower(to_address) != lower('TMerfyf1KwvKeszfVoLH3PEJH52fC2DENq') -- Burn address of tron
                    and lower(from_address) != lower('TMerfyf1KwvKeszfVoLH3PEJH52fC2DENq')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(this.date))
                            from {{ this }} as this
                        )
                    {% endif %}
            )
            {% else %}
                select
                    block_timestamp,
                    block_number,
                    tx_hash,
                    trace_index as index,
                    from_address,
                    to_address,
                    amount_precise as amount
                from
                {% if chain == "arbitrum" %}
                    {{ source('ARBITRUM_FLIPSIDE', 'ez_native_transfers') }}
                {% elif chain == "base" %}
                    {{ source('BASE_FLIPSIDE', 'ez_native_transfers') }}
                {% elif chain == "ethereum" %}
                    {{ source('ETHEREUM_FLIPSIDE', 'ez_native_transfers') }}
                {% endif %} t1
                where to_address != from_address
                    and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
                    and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(this.date))
                            from {{ this }} as this
                        )
                    {% endif %}
                )
            {% endif %}
    {% endif %}
select
    DATE_TRUNC(DAY, t1.block_timestamp) as date,
    t1.tx_hash,
    MAX(coalesce(t1.amount * price, 0)) as amount_usd
from transfers t1
left join prices
    on prices.date = t1.block_timestamp::date
group by 1,2
{% if chain == "near" %}
    qualify row_number() over (partition by tx_hash,index order by block_timestamp desc) = 1
{% endif %}
),

-- token transfers including stablecoin transfers
token_transfers AS (
    SELECT
        DATE_TRUNC(DAY, block_timestamp) as date,
        tx_hash,
        MAX(amount_usd) as amount_usd
    FROM {{ ref("fact_" ~ chain ~ "_token_transfers_filtered") }}
    WHERE amount_usd is not null
        {% if is_incremental() %}
            and block_timestamp >= (
                select dateadd('day', -3, max(this.date))
                from {{ this }} as this
            )
        {% endif %}
    GROUP BY 1, 2
),

unioned AS (
    select * from native_transfers
    union all
    select * from token_transfers
),

totals AS (
    SELECT
        date,
        count(distinct tx_hash) as total_txs,
        sum(amount_usd) as total_usd
    FROM unioned
    GROUP BY 1
)

SELECT
    date,
    total_usd,
    total_txs,
    total_usd / total_txs as avg_tx_value
FROM totals
ORDER BY 1 DESC
{% endmacro %}
