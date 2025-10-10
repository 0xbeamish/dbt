{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOLANA_2XLG",
        unique_key=["date", "app"]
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
    'fact_solana_address_balances_forward_filled_2025_q3',
    'fact_solana_address_balances_forward_filled_2025_q4'
] %}

-- For incremental runs, only scan the table for the latest quarter
-- For full refreshes, scan all of the forward filled balances tables and union them together
{% if is_incremental() %}
    balances AS (
        SELECT
            b.date,
            a.app,
            a.friendly_name,
            a.category,
            a.sub_category,
            SUM(b.balance) as tvl
        FROM valid_apps a
        INNER JOIN {{ ref(solana_balance_tables | last) }} b
            ON a.address = b.address
        WHERE
            b.date >= (SELECT dateadd('day', -3, MAX(date)) FROM {{ ref(solana_balance_tables | last) }})
        GROUP BY 1, 2, 3, 4, 5
    )
{% else %}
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
        WHERE
            1=1
        GROUP BY 1, 2, 3, 4, 5
    ){% if not loop.last %},{% endif %}

    {% endfor %}
    , balances AS (
        -- Union all the results
        {% for table in solana_balance_tables %}
        SELECT date, app, friendly_name, category, sub_category, tvl
        FROM {{ table }}_balances
        {% if not loop.last %}UNION ALL{% endif %}
        {% endfor %}
    )
{% endif %}
SELECT
    *
FROM balances
qualify row_number() over (partition by date, app order by date desc) = 1
