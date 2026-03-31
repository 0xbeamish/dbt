{#
    Generates CTEs for qualified MPP participant metrics.

    Seller qualification (consistent with x402):
      - fraud_flag = 0 (unless filter_fraud_flag=false, for by_version)
      - >2 real transactions per day per dimension
      - ≥2 unique buyers per day per dimension

    Buyer definition:
      - fraud_flag = 0 only, no further threshold

    Parameters:
      dimension_columns (list): columns to partition by, e.g. [] for total, ['token_address'], ['fraud_flag']
      include_buyers (bool): set false for by_version (buyers only exist in fraud_flag=0)
      filter_fraud_flag (bool): set false for by_version (groups by fraud_flag instead of filtering)

    Output CTEs (caller references these by name):
      - mpp_real_txns
      - mpp_qualified_sellers
      - mpp_daily_qualified_sellers
      - mpp_daily_qualified_buyers      (if include_buyers)
      - mpp_new_qualified_sellers
      - mpp_new_qualified_buyers         (if include_buyers)
#}

{% macro mpp_qualified_participants(dimension_columns=[], include_buyers=true, filter_fraud_flag=true) %}

{% set dim_cols = dimension_columns | join(', ') %}
{% set dim_cols_prefix = dim_cols ~ ', ' if dim_cols else '' %}
{% set partition_prefix = 'partition by ' ~ dim_cols ~ ', ' if dim_cols else 'partition by ' %}

mpp_real_txns as (
    select t.block_date as date, t.payer as buyer,
        f.value::varchar as seller, t.token_address,
        'Charge' as payment_type, t.fraud_flag
    from {{ ref('transform_mpp_txns') }} t,
        lateral flatten(input => t.all_recipients) f
    {% if filter_fraud_flag %}where t.fraud_flag = 0{% endif %}
    union all
    select block_date as date, payer as buyer, payee as seller, token_address,
        'Session' as payment_type, fraud_flag
    from {{ ref('transform_mpp_sessions') }}
    {% if filter_fraud_flag %}where fraud_flag = 0{% endif %}
),

mpp_qualified_sellers as (
    select date, {{ dim_cols_prefix }}seller
    from mpp_real_txns
    group by date, {{ dim_cols_prefix }}seller
    having count(*) > 2 and count(distinct buyer) >= 2
),

mpp_daily_qualified_sellers as (
    select date, {{ dim_cols_prefix }}count(distinct seller) as qualified_sellers
    from mpp_qualified_sellers
    group by date{{ ', ' ~ dim_cols if dim_cols else '' }}
),

{% if include_buyers %}
mpp_daily_qualified_buyers as (
    select date, {{ dim_cols_prefix }}count(distinct buyer) as qualified_buyers
    from mpp_real_txns
    group by date{{ ', ' ~ dim_cols if dim_cols else '' }}
),
{% endif %}

mpp_new_qualified_sellers as (
    select date, {{ dim_cols_prefix }}count(*) as new_qualified_sellers
    from (
        select date, {{ dim_cols_prefix }}seller,
            row_number() over ({{ partition_prefix }}seller order by date) as rn
        from mpp_qualified_sellers
    )
    where rn = 1
    group by date{{ ', ' ~ dim_cols if dim_cols else '' }}
)

{% if include_buyers %}
, mpp_new_qualified_buyers as (
    select date, {{ dim_cols_prefix }}count(*) as new_qualified_buyers
    from (
        select date, {{ dim_cols_prefix }}buyer,
            row_number() over ({{ partition_prefix }}buyer order by date) as rn
        from mpp_real_txns
    )
    where rn = 1
    group by date{{ ', ' ~ dim_cols if dim_cols else '' }}
)
{% endif %}

{% endmacro %}
