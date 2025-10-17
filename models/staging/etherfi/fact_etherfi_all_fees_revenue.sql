-- fact_etherfi_all_revenue

{{
    config(
        materialized="table",
        snowflake_warehouse="ETHERFI",
    )
}}

SELECT * FROM {{ ref('fact_etherfi_protocol_fees') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_ssv_revenue') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_obol_revenue') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_withdrawal_fees') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_misc_eigen_revenue') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_steth_rebase_revenue') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_cash_transaction_fees') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_cash_cashbacks') }}

UNION ALL

SELECT * FROM {{ ref('fact_etherfi_vault_fees') }}

ORDER BY block_timestamp DESC, event_index DESC