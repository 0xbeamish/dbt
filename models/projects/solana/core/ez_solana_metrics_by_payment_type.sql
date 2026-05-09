{{
    config(
        materialized="incremental",
        unique_key=["date", "payment_type"],
        snowflake_warehouse="SOLANA",
        database="solana",
        schema="core",
        alias="ez_metrics_by_payment_type",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", modules.datetime.date.today() - modules.datetime.timedelta(days=3)) %}

-- Payment types are mutually exclusive by design:
-- - card: transfers TO known card deposit addresses (Exodus, Solayer)
-- - p2p: transfers OF specific P2P tokens (Sling Money) or FROM known P2P wallets (PayPal)
-- - b2b: transfers FROM known B2B wallets (Fireblocks)
-- No double-counting occurs because the fact tables filter on different address directions/tokens

with card_payments as (
    select date, payment_type, sum(amount) as amount
    from {{ ref('fact_solana_stablecoin_card_payments') }}
    WHERE 1=1 
    {% if is_incremental() %}
        {% if var("backfill_date", none) %}
            AND date >= DATE('{{ var("backfill_date") }}')
        {% else %}
            AND date >= (select max(date) from {{ this }})
        {% endif %}
    {% endif %}
    group by 1, 2
),

p2p_payments as (
    select date, payment_type, sum(amount) as amount
    from {{ ref('fact_solana_stablecoin_p2p_payments') }}
    WHERE 1=1 
    {% if is_incremental() %}
        {% if var("backfill_date", none) %}
            AND date >= DATE('{{ var("backfill_date") }}')
        {% else %}
            AND date >= (select max(date) from {{ this }})
        {% endif %}
    {% endif %}
    group by 1, 2
),

b2b_payments as (
    select date, payment_type, sum(amount) as amount
    from {{ ref('fact_solana_stablecoin_b2b_payments') }}
    WHERE 1=1 
    {% if is_incremental() %}
        {% if var("backfill_date", none) %}
            AND date >= DATE('{{ var("backfill_date") }}')
        {% else %}
            AND date >= (select max(date) from {{ this }})
        {% endif %}
    {% endif %}
    group by 1, 2
),

date_spine as (
    {{ custom_date_spine(ctes_list=['card_payments', 'p2p_payments', 'b2b_payments'], column_name='payment_type') }}
)

select
    date_spine.date,
    date_spine.payment_type,
    coalesce(card_payments.amount, 0) + coalesce(p2p_payments.amount, 0) + coalesce(b2b_payments.amount, 0) as real_payment_volume,
from date_spine
left join card_payments using (date, payment_type)
left join p2p_payments using (date, payment_type)
left join b2b_payments using (date, payment_type)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
