{{ config(
    alias="fact_address_balances",
    materialized="view",
    database="GOLD",
    schema="SVM",
    tags=["svm", "unified"],
    group="svm_all"
) }}

{# Unified SVM address balances — UNION ALL across SVM chains.
   Currently Solana only. As new SVM chains are added, UNION ALL here. #}

select * from {{ ref("gold_solana_address_balances") }}
