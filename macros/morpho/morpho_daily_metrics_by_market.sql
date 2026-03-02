{% macro morpho_daily_metrics_by_market(chain, protocol_name) %}

{% set no_pendle_chains = ['katana', 'polygon', 'unichain', 'plume', 'worldchain', 'monad'] %}

with prices_daily as (
     {% if chain == 'bsc' %}
        {% set dune_chain = 'bnb' %}
        {{ get_daily_token_prices_for_chain(chain=dune_chain, dune_24hr_volume_threshold=100000) }} -- Need this for Lista on BNB but pricing is too bad on other chains, esp for low liquidity coins
    {% else %}
        {{ get_multiple_coingecko_price_with_latest(chain=chain) }}
    {% endif %}
)

, date_market_token_spine as (
    select
        distinct
        d.date,
        m.id,
        m.loan_token,
        m.collateral_token
    from {{ref('dim_date_spine')}} d
    cross join {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_events_agg') }} m
    -- Exclude current day (incomplete data) to prevent metrics drift across ALL Morpho chains.
    -- Flipside data has variable lag, so same-day metrics are unreliable until day closes.
    -- This is intentional cross-chain behavior, not Optimism-specific.
    WHERE d.date between (select min(block_timestamp) from {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_events_agg') }}) and to_date(sysdate()) - 1
)
, sparse as (
    SELECT
        sum(supply_amount) over (partition by id order by block_timestamp asc) as cum_supply_native,
        sum(borrow_amount) over (partition by id order by block_timestamp asc) as cum_borrow_native,
        sum(collat_amount) over (partition by id order by block_timestamp asc) as cum_collat_native,
        case when action = 'borrow interest' and borrow_amount_usd < 1e7 then borrow_amount_usd ELSE 0 END as interest_fees, -- Filter out massive fee events greater than $10m
        case when action = 'borrow interest' and borrow_amount < 1e7 then borrow_amount ELSE 0 END as interest_fees_native, -- Filter out massive fee events greater than $10m
        supply_amount,
        borrow_amount,
        collat_amount,
        usr,
        id,
        loan_token,
        collateral_token,
        lltv,
        chain,
        transaction_hash,
        block_timestamp,
        action
    FROM {{ ref('fact_' ~ protocol_name ~ '_' ~ chain ~ '_events_agg') }}
)
, eod_values as (
    SELECT
        block_timestamp::date as date,
        id,
        loan_token,
        collateral_token,
        max_by(cum_supply_native, block_timestamp) as eod_supply,
        max_by(cum_borrow_native, block_timestamp) as eod_borrow,
        max_by(cum_collat_native, block_timestamp) as eod_collat,
        sum(interest_fees) as interest_fees,
        sum(interest_fees_native) as interest_fees_native
    FROM sparse
    GROUP BY 1,2,3,4
)
, joined as (
    SELECT
        dmts.date,
        dmts.id,
        dmts.loan_token,
        dmts.collateral_token,
        eod_supply as supply,
        eod_borrow as borrow,
        eod_collat as collat,
        interest_fees,
        interest_fees_native
    FROM date_market_token_spine dmts
    LEFT JOIN eod_values USING(date,id, loan_token, collateral_token)
)
, filled as (
    SELECT
        date,
        id,
        loan_token,
        collateral_token,
        COALESCE(
            supply,
            LAST_VALUE(supply) IGNORE NULLS OVER (
                PARTITION BY id
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            )
        ) as filled_supply_native,
        COALESCE(
            borrow,
            LAST_VALUE(borrow) IGNORE NULLS OVER (
                PARTITION BY id
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            )
        ) as filled_borrow_native,
        COALESCE(
            collat,
            LAST_VALUE(collat) IGNORE NULLS OVER (
                PARTITION BY id
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            )
        ) as filled_collat_native,
        interest_fees,
        interest_fees_native
    FROM joined
)
{% if chain not in no_pendle_chains %}
, pendle_assets AS (
    SELECT
        DISTINCT
        chain,
        pt_address,
        sy_address,
        yield_token,
        pt.symbol as pt_symbol
    FROM
        {{ ref('fact_pendle_sy_info') }}
    LEFT JOIN {{ ref('dim_pendle_ethereum_market_metadata') }} USING(sy_address)
    LEFT JOIN {{ ref('dim_pendle_pt_metadata') }} pt USING(pt_address)
    WHERE yield_token is not null
)
{% endif %}

, filled_with_usd as (
    SELECT
        f.date,
        id,
        loan_token,
        pl.symbol as loan_symbol,
        collateral_token,
        {% if chain not in no_pendle_chains %}
        coalesce(p.pt_symbol, pc.symbol) AS collat_symbol,
        {% else %}
        pc.symbol AS collat_symbol,
        {% endif %}
        pl.price,
        filled_supply_native,
        filled_supply_native * pl.price as filled_supply_usd,
        filled_borrow_native,
        filled_borrow_native * pl.price as filled_borrow_usd,
        filled_collat_native,
        filled_collat_native * pc.price as filled_collat_usd,
        interest_fees_native,
        interest_fees
    FROM filled f
    LEFT JOIN prices_daily pl
        ON pl.contract_address = f.loan_token
        AND pl.date = f.date
    {% if chain not in no_pendle_chains %}
    LEFT JOIN pendle_assets p ON lower(p.pt_address) = lower(f.collateral_token) AND p.chain = '{{ chain }}'
    LEFT JOIN prices_daily pc
        ON ((lower(pc.contract_address) = lower(f.collateral_token) or lower(pc.contract_address) = lower(p.yield_token))
        OR  (f.collateral_token = '0x0000000000000000000000000000000000000000' AND pc.contract_address LIKE '%native'))
        AND pc.date = f.date
    {% else %}
    LEFT JOIN prices_daily pc
        ON (lower(pc.contract_address) = lower(f.collateral_token)
        OR  (f.collateral_token = '0x0000000000000000000000000000000000000000' AND pc.contract_address LIKE '%native'))
        AND pc.date = f.date
    {% endif %}
)
SELECT
    date,
    '{{ chain }}' as chain,
    id,
    loan_token,
    loan_symbol,
    collateral_token,
    collat_symbol,
    sum(filled_collat_native) as collat_native,
    sum(filled_collat_usd) as collateral,
    sum(filled_supply_native) as supply_native,
    sum(filled_supply_usd) as supply,
    sum(filled_borrow_native) as borrow_native,
    sum(filled_borrow_usd) as borrow,
    sum(coalesce(filled_supply_usd, 0) + coalesce(filled_collat_usd, 0) - coalesce(filled_borrow_usd, 0)) as tvl,
    sum(interest_fees_native) as interest_fees_native,
    sum(interest_fees) as interest_fees
FROM filled_with_usd
WHERE TRUE
GROUP BY 1, 2, 3, 4, 5, 6, 7

{% endmacro %}
