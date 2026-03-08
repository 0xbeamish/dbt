{% macro get_pendle_markets_for_chain(chain) %}

    {%- set v6_factories = {
        'ethereum': '0x6d247b1c044fA1E22e6B04fA9F71Baf99EB29A9f',
        'arbitrum': '0x49F2f7002669E0e4425Fa0203975625Ab4af3143',
        'bsc': '0x80cE46449DF1c977f6ba60495125ce282F83DdFB',
        'base': '0x81E80A50E56d10C501fF17B5Fe2F662bd9EA4590',
        'optimism': '0x95a937f7064C75C6Bc257160088C0a9D58cca333',
    } -%}

    with
        {# V5 markets from Flipside decoded event logs #}
        v5_pt_addresses as (
            SELECT
                LOWER(DECODED_LOG:PT::STRING) as pt_address,
                LOWER(DECODED_LOG:market::STRING) as market_address,
                block_timestamp
            FROM
                {% if chain == 'arbitrum' %}
                    {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
                {% elif chain == 'base' %}
                    {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
                {% elif chain == 'bsc' %}
                    {{ source('BSC_FLIPSIDE', 'ez_decoded_event_logs') }}
                {% elif chain == 'ethereum' %}
                    {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
                {% elif chain == 'optimism' %}
                    {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
                {% elif chain == 'plasma' %}
                    {{ ref('fact_plasma_decoded_events') }}
                {% endif %}
            WHERE
                event_name = 'CreateNewMarket'
                {% if is_incremental() %}
                    AND block_timestamp > dateadd(day, -3, to_date(sysdate()))
                {% else %}
                    AND block_timestamp > '2022-11-22'
                {% endif %}
        ),

        {# V6 markets from raw event logs (Flipside lacks V6 ABIs).
           V6 CreateNewMarket event has topics in a different order than V5:
             topics[0] = event signature (0xae811fae...)
             topics[1] = PT address (indexed)
             topics[2] = market/LP address (indexed)
           This was verified against known V6 markets on Pendle UI and is running in prod. #}
        {% if chain != 'plasma' and chain in v6_factories %}
        v6_pt_addresses as (
            SELECT
                LOWER('0x' || SUBSTR(topics[2]::string, 27, 40)) as market_address,
                LOWER('0x' || SUBSTR(topics[1]::string, 27, 40)) as pt_address,
                block_timestamp
            FROM
                {% if chain == 'arbitrum' %}
                    {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
                {% elif chain == 'base' %}
                    {{ source('BASE_FLIPSIDE', 'fact_event_logs') }}
                {% elif chain == 'bsc' %}
                    {{ source('BSC_FLIPSIDE', 'fact_event_logs') }}
                {% elif chain == 'ethereum' %}
                    {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
                {% elif chain == 'optimism' %}
                    {{ source('OPTIMISM_FLIPSIDE', 'fact_event_logs') }}
                {% endif %}
            WHERE
                LOWER(contract_address) = LOWER('{{ v6_factories[chain] }}')
                AND topics[0]::string = '0xae811fae25e2770b6bd1dcb1475657e8c3a976f91d1ebf081271db08eef920af'
                {% if is_incremental() %}
                    AND block_timestamp > dateadd(day, -3, to_date(sysdate()))
                {% else %}
                    AND block_timestamp > '2022-11-22'
                {% endif %}
        ),
        {% endif %}

        {# Union V5 + V6 markets #}
        pt_addresses as (
            SELECT * FROM v5_pt_addresses
            {% if chain != 'plasma' and chain in v6_factories %}
            UNION ALL
            SELECT * FROM v6_pt_addresses
            {% endif %}
        ),

        -- Filter to get new SY addresses related to new PTs
        sy_addresses as (
            SELECT
                LOWER('0x' || SUBSTR(input, 35, 40)) as sy_address,
                LOWER('0x' || SUBSTR(OUTPUT, 27, 40)) as pt_address
            FROM
                {% if chain == 'arbitrum' %}
                    {{ source('ARBITRUM_FLIPSIDE', 'fact_traces') }}
                {% elif chain == 'base' %}
                    {{ source('BASE_FLIPSIDE', 'fact_traces') }}
                {% elif chain == 'bsc' %}
                    {{ source('BSC_FLIPSIDE', 'fact_traces') }}
                {% elif chain == 'ethereum' %}
                    {{ source('ETHEREUM_FLIPSIDE', 'fact_traces') }}
                {% elif chain == 'optimism' %}
                    {{ source('OPTIMISM_FLIPSIDE', 'fact_traces') }}
                {% elif chain == 'plasma' %}
                    {{ ref('fact_plasma_traces') }}
                {% endif %}
            WHERE
                SUBSTR(input, 0, 10) = '0xe28a68b6'
                AND SUBSTR(input, 35, 40) is not null
                AND pt_address IN (SELECT pt_address FROM pt_addresses)
                {% if is_incremental() %}
                    AND block_timestamp > dateadd(day, -3, to_date(sysdate()))
                {% else %}
                    AND block_timestamp > '2022-11-22'
                {% endif %}
        ),

        {# Fallback: SY addresses from RPC-based PT metadata (version-agnostic) #}
        rpc_sy_addresses as (
            SELECT
                LOWER(a.value:pt_address::string) as pt_address,
                LOWER(a.value:sy_address::string) as sy_address
            FROM {{ source('PROD_LANDING', 'raw_pendle_pt_metadata') }},
            LATERAL FLATTEN(input => parse_json(source_json)) a
            WHERE a.value:chain::string = '{{ chain }}'
            AND a.value:sy_address::string IS NOT NULL
            AND a.value:sy_address::string != ''
            QUALIFY ROW_NUMBER() OVER (
                PARTITION BY LOWER(a.value:pt_address::string)
                ORDER BY extraction_date DESC
            ) = 1
        )
    -- Final query to combine all the information into the dim_pendle_markets_data table
    , combined as (
        SELECT
            p.market_address,
            p.pt_address,
            COALESCE(s.sy_address, r.sy_address) as sy_address,
            MAX(block_timestamp) as block_timestamp
        FROM
            pt_addresses p
        LEFT JOIN
            sy_addresses s ON p.pt_address = s.pt_address
        LEFT JOIN
            rpc_sy_addresses r ON p.pt_address = r.pt_address
        GROUP BY
            p.market_address,
            p.pt_address,
            COALESCE(s.sy_address, r.sy_address)
    )
    SELECT
        market_address,
        pt_address,
        sy_address,
        block_timestamp
    FROM combined
    QUALIFY ROW_NUMBER() OVER (PARTITION BY market_address ORDER BY block_timestamp DESC) = 1
{% endmacro %}
