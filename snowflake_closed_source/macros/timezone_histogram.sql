{% macro timezone_histogram(chain) %}
    with
        timezone_transactions as (
            select
                {% if chain in ("solana") %} value::string as address,
                {% elif chain in ("ton") %} transaction_account as address,
                {% else %} from_address as address,
                {% endif %}
                sum(
                    case
                        when block_timestamp::time between '00:00:00' and '00:59:59'
                        then 1
                        else 0
                    end
                ) as hour_00,
                sum(
                    case
                        when block_timestamp::time between '01:00:00' and '01:59:59'
                        then 1
                        else 0
                    end
                ) as hour_01,
                sum(
                    case
                        when block_timestamp::time between '02:00:00' and '02:59:59'
                        then 1
                        else 0
                    end
                ) as hour_02,
                sum(
                    case
                        when block_timestamp::time between '03:00:00' and '03:59:59'
                        then 1
                        else 0
                    end
                ) as hour_03,
                sum(
                    case
                        when block_timestamp::time between '04:00:00' and '04:59:59'
                        then 1
                        else 0
                    end
                ) as hour_04,
                sum(
                    case
                        when block_timestamp::time between '05:00:00' and '05:59:59'
                        then 1
                        else 0
                    end
                ) as hour_05,
                sum(
                    case
                        when block_timestamp::time between '06:00:00' and '06:59:59'
                        then 1
                        else 0
                    end
                ) as hour_06,
                sum(
                    case
                        when block_timestamp::time between '07:00:00' and '07:59:59'
                        then 1
                        else 0
                    end
                ) as hour_07,
                sum(
                    case
                        when block_timestamp::time between '08:00:00' and '08:59:59'
                        then 1
                        else 0
                    end
                ) as hour_08,
                sum(
                    case
                        when block_timestamp::time between '09:00:00' and '09:59:59'
                        then 1
                        else 0
                    end
                ) as hour_09,
                sum(
                    case
                        when block_timestamp::time between '10:00:00' and '10:59:59'
                        then 1
                        else 0
                    end
                ) as hour_10,
                sum(
                    case
                        when block_timestamp::time between '11:00:00' and '11:59:59'
                        then 1
                        else 0
                    end
                ) as hour_11,
                sum(
                    case
                        when block_timestamp::time between '12:00:00' and '12:59:59'
                        then 1
                        else 0
                    end
                ) as hour_12,
                sum(
                    case
                        when block_timestamp::time between '13:00:00' and '13:59:59'
                        then 1
                        else 0
                    end
                ) as hour_13,
                sum(
                    case
                        when block_timestamp::time between '14:00:00' and '14:59:59'
                        then 1
                        else 0
                    end
                ) as hour_14,
                sum(
                    case
                        when block_timestamp::time between '15:00:00' and '15:59:59'
                        then 1
                        else 0
                    end
                ) as hour_15,
                sum(
                    case
                        when block_timestamp::time between '16:00:00' and '16:59:59'
                        then 1
                        else 0
                    end
                ) as hour_16,
                sum(
                    case
                        when block_timestamp::time between '17:00:00' and '17:59:59'
                        then 1
                        else 0
                    end
                ) as hour_17,
                sum(
                    case
                        when block_timestamp::time between '18:00:00' and '18:59:59'
                        then 1
                        else 0
                    end
                ) as hour_18,
                sum(
                    case
                        when block_timestamp::time between '19:00:00' and '19:59:59'
                        then 1
                        else 0
                    end
                ) as hour_19,
                sum(
                    case
                        when block_timestamp::time between '20:00:00' and '20:59:59'
                        then 1
                        else 0
                    end
                ) as hour_20,
                sum(
                    case
                        when block_timestamp::time between '21:00:00' and '21:59:59'
                        then 1
                        else 0
                    end
                ) as hour_21,
                sum(
                    case
                        when block_timestamp::time between '22:00:00' and '22:59:59'
                        then 1
                        else 0
                    end
                ) as hour_22,
                sum(
                    case
                        when block_timestamp::time between '23:00:00' and '23:59:59'
                        then 1
                        else 0
                    end
                ) as hour_23,
                max(block_timestamp) as latest_inclusion_timestamp
            {% if chain in ("celo", "ton") %}
                from pc_dbt_db.prod.fact_{{ chain }}_transactions
            {% elif chain == "tron" %} from tron_allium.raw.transactions
            {% elif chain == "solana" %}
                from
                    {{ source('SOLANA_FLIPSIDE', 'fact_transactions') }},
                    lateral flatten(input => signers)
            {% elif chain == 'arbitrum' %}
                from {{ source('ARBITRUM_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'avalanche' %}
                from {{ source('AVALANCHE_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'base' %}
                from {{ source('BASE_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'bsc' %}
                from {{ source('BSC_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'ethereum' %}
                from {{ source('ETHEREUM_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'optimism' %}
                from {{ source('OPTIMISM_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'polygon' %}
                from {{ source('POLYGON_FLIPSIDE', 'fact_transactions') }}
            {% endif %}
            {% if chain in ("ton") %}
                where transaction_account_workchain <> -1
            {% endif %}
            {% if is_incremental() %}
                    {% if chain in ("ton") %} and
                {% else %} where
                {% endif %}
                    block_timestamp
                    > (select max(latest_inclusion_timestamp) from {{ this }})
            {% endif %}
            group by 1
        )
    select
        address,
        '{{ chain }}' as chain,
        {% if is_incremental() %}
            -- When the model is incremental, sum up the values from both
            -- timezone_transactions and the current table (t)
            {% for hour in range(0, 24) %}
                coalesce(
                    timezone_transactions.hour_{{ "%02d" | format(hour) }},
                    0
                ) + coalesce(
                    t.hour_{{ "%02d" | format(hour) }}, 0
                ) as hour_{{ "%02d" | format(hour) }},
            {% endfor %}
            -- Use the latest timestamp between the two tables
            coalesce(
                timezone_transactions.latest_inclusion_timestamp,
                t.latest_inclusion_timestamp
            ) as latest_inclusion_timestamp
        {% else %}
            {% for hour in range(0, 24) %} hour_{{ "%02d" | format(hour) }},
            {% endfor %}
            latest_inclusion_timestamp
        {% endif %}
    from timezone_transactions
    {% if is_incremental() %} left join {{ this }} t using (address) {% endif %}

{% endmacro %}
