{{
    config(
        materialized="table",
        snowflake_warehouse="SOLANA_2XLG",
        unique_key=["date", "app"],
    )
}}

WITH valid_apps AS (
    select distinct
        address,
        contract.name,
        contract.chain,
        contract.artemis_category_id as category,
        contract.artemis_sub_category_id as sub_category,
        contract.artemis_application_id as app,
        contract.friendly_name
    from {{ ref("dim_all_addresses_labeled_gold") }} as contract
    where chain = 'solana' and type ilike '%pool'
),

{% set solana_balance_tables = [
    'fact_solana_address_balances_forward_filled_2024_h1',
    'fact_solana_address_balances_forward_filled_2024_h2',
    'fact_solana_address_balances_forward_filled_2025_q1',
    'fact_solana_address_balances_forward_filled_2025_q2',
    'fact_solana_address_balances_forward_filled_2025_q3'
] %}

{% for table in solana_balance_tables %}
{{ table }}_balances AS (
    SELECT
        b.date,
        a.app,
        a.friendly_name,
        a.category,
        a.sub_category,
        SUM(b.balance) as tvl
    FROM valid_apps a
    INNER JOIN {{ ref(table) }} b
        ON a.address = b.address
    GROUP BY 1, 2, 3, 4, 5
){% if not loop.last %},{% endif %}

{% endfor %}

-- Union all the results
{% for table in solana_balance_tables %}
SELECT date, app, friendly_name, category, sub_category, tvl
FROM {{ table }}_balances
{% if not loop.last %}UNION ALL{% endif %}
{% endfor %}
