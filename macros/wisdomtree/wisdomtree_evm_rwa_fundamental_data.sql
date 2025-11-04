{% macro wisdomtree_evm_rwa_fundamental_data(chain) %}

WITH 
    contract_addresses AS (
        SELECT
            ticker,
            contract_address,
            chain
        FROM {{ ref("wisdomtree_contract_addresses") }}
        WHERE chain = '{{ chain }}'
    ),

    token_transfers AS (
        SELECT
            DATE(t.block_timestamp) AS date,
            c.ticker,
            c.chain,
            LOWER(t.contract_address) AS contract_address,
            LOWER(t.from_address) AS from_address,
            LOWER(t.to_address) AS to_address,
            t.tx_hash,
            t.amount
        FROM 
        {% if chain == "arbitrum" %}
            {{ source('ARBITRUM_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "avalanche" %}
            {{ source('AVALANCHE_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "base" %}
            {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "ethereum" %}
            {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        {% elif chain == "optimism" %}
            {{ source('OPTIMISM_FLIPSIDE', 'ez_token_transfers') }}
        {% endif %} AS t
        JOIN contract_addresses c 
          ON LOWER(t.contract_address) = LOWER(c.contract_address)
    ),

    dau_addresses AS (
        SELECT date, from_address AS address 
        FROM token_transfers 
        WHERE from_address <> '0x0000000000000000000000000000000000000000'

        UNION ALL

        SELECT date, to_address AS address 
        FROM token_transfers 
        WHERE to_address <> '0x0000000000000000000000000000000000000000'
    ),

    daily_dau AS (
        SELECT date, COUNT(DISTINCT address) AS dau
        FROM dau_addresses
        GROUP BY 1
    ),

    -- token holder deltas
    holder_deltas AS (
        SELECT
            date,
            ticker,
            chain,
            contract_address,
            to_address   AS address,
            SUM(amount)  AS delta
        FROM token_transfers
        GROUP BY 1,2,3,4,5

        UNION ALL

        SELECT
            date,
            ticker,
            chain,
            contract_address,
            from_address AS address,
            -SUM(amount) AS delta
        FROM token_transfers
        GROUP BY 1,2,3,4,5
    ),

    holder_deltas_clean AS (
        SELECT *
        FROM holder_deltas
        WHERE address <> '0x0000000000000000000000000000000000000000'
    ),

    running_balances AS (
        SELECT
            ticker,
            chain,
            contract_address,
            address,
            date,
            SUM(delta) OVER (
                PARTITION BY ticker, chain, contract_address, address
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS balance
        FROM holder_deltas_clean
    ),

    -- build full date spine first
    date_spine AS (
        SELECT date FROM {{ ref("dim_date_spine") }}
    ),

    address_universe AS (
        SELECT DISTINCT
            ticker,
            chain,
            contract_address,
            address
        FROM holder_deltas_clean
    ),

    date_address_spine AS (
        SELECT
            d.date,
            a.ticker,
            a.chain,
            a.contract_address,
            a.address
        FROM date_spine d
        CROSS JOIN address_universe a
    ),

    balances_filled AS (
        SELECT
            s.date,
            s.ticker,
            s.chain,
            s.contract_address,
            s.address,
            LAST_VALUE(r.balance IGNORE NULLS) OVER (
                PARTITION BY s.ticker, s.chain, s.contract_address, s.address
                ORDER BY s.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS balance
        FROM date_address_spine s
        LEFT JOIN running_balances r
          ON s.date = r.date
         AND s.ticker = r.ticker
         AND s.chain = r.chain
         AND s.contract_address = r.contract_address
         AND s.address = r.address
    ),

    positive_balances AS (
        SELECT
            date,
            ticker,
            chain,
            contract_address,
            address
        FROM balances_filled
        WHERE balance > 0
    ),

    daily_holders AS (
        SELECT
            date,
            ticker,
            chain,
            contract_address,
            COUNT(DISTINCT address) AS holder_count
        FROM positive_balances
        GROUP BY 1,2,3,4
    ),

    base_aggregates AS (
        SELECT
            t.date,
            t.ticker,
            t.chain,
            t.contract_address,
            COUNT(DISTINCT t.tx_hash) AS txns,

            SUM(CASE WHEN t.from_address = '0x0000000000000000000000000000000000000000' THEN t.amount ELSE 0 END) AS mints_native,
            SUM(CASE WHEN t.to_address   = '0x0000000000000000000000000000000000000000' THEN t.amount ELSE 0 END) AS burns_native,
            SUM(CASE WHEN t.from_address <> '0x0000000000000000000000000000000000000000'
                      AND t.to_address   <> '0x0000000000000000000000000000000000000000'
                     THEN t.amount ELSE 0 END) AS transfer_volume_native
        FROM token_transfers t
        GROUP BY 1,2,3,4
    )

SELECT
    b.date,
    b.ticker,
    b.chain,
    b.contract_address,
    b.txns,
    b.mints_native,
    b.burns_native,
    b.transfer_volume_native,

    SUM(b.mints_native - b.burns_native) OVER (
        PARTITION BY b.ticker, b.chain
        ORDER BY b.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS balance_native,

    d.dau,
    h.holder_count

FROM base_aggregates b
LEFT JOIN daily_dau d
  ON d.date = b.date
LEFT JOIN daily_holders h
  ON h.date = b.date
 AND h.ticker = b.ticker
 AND h.chain  = b.chain
 AND h.contract_address = b.contract_address

{% endmacro %}