{{ config(
    alias="fact_token_transfers",
    materialized="view",
    database="GOLD",
    schema="SVM",
    tags=["svm", "unified"],
    group="svm_all"
) }}

{# Unified SVM token transfers — UNION ALL across SVM chains.
   Currently Solana only. As new SVM chains are added, UNION ALL here. #}

select * from {{ ref("gold_solana_token_transfers") }}
