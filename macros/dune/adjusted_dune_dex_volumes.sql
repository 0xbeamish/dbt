{% macro adjusted_dune_dex_volumes(chain) %}
    {% set coingecko_chain = 'avalanche' if chain == 'avalanche_c'
        else ('bsc' if chain == 'bnb'
        else ('polygon-zkevm' if chain == 'zkevm'
        else ('flare-network' if chain == 'flare'
        else chain))) %}

    WITH coingecko_latest_prices AS (
        {{ get_multiple_coingecko_price_with_latest(coingecko_chain) }}
    )

    , dex_trades_with_tx_count AS (
        SELECT *,
            COUNT(*) OVER (PARTITION BY DATE(block_time), tx_hash_hex, tx_from_hex) AS tx_count
        FROM {{ source("DUNE_DEX_VOLUMES", "trades") }}
        WHERE blockchain = '{{ chain }}'
        {% if is_incremental() %}
            AND DATE(block_time) >= (SELECT MAX(this.date) FROM {{ this }} AS this)
        {% endif %}
    )

    SELECT 
        DATE(block_time) AS date,
        SUM(COALESCE(amount_usd, 0)) AS daily_volume_adjusted
    FROM dex_trades_with_tx_count AS dex_trades

    LEFT JOIN coingecko_latest_prices AS token_bought_price
        ON DATE(dex_trades.block_time) = token_bought_price.date
        AND LOWER(dex_trades.token_bought_address_hex) = LOWER(token_bought_price.contract_address)

    LEFT JOIN coingecko_latest_prices AS token_sold_price
        ON DATE(dex_trades.block_time) = token_sold_price.date
        AND LOWER(dex_trades.token_sold_address_hex) = LOWER(token_sold_price.contract_address)

    WHERE
        (
            ((token_bought_price.price IS NULL OR token_sold_price.price IS NULL) AND amount_usd < 1000000)
            OR (
                (token_bought_price.price * token_bought_amount) / NULLIF(token_sold_price.price * token_sold_amount, 0)
                BETWEEN 0.5 AND 2.5
            )
        )
        AND tx_count < 100

    GROUP BY 1
{% endmacro %}
