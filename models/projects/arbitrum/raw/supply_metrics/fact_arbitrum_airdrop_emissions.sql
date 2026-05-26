{{
    config(
        meta={"share_view_name": "fact_arbitrum_airdrop_emissions"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="table",
        snowflake_warehouse="ARBITRUM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT * FROM (VALUES
    (
        '2023-03-23',
        'Airdrop',
        1.162 * 1e9, -- User airdrop
        'https://docs.arbitrum.foundation/airdrop-eligibility-distribution#distribution-post-aips-11-and-12'
    ),
    (
        '2023-03-23', 
        'Airdrop',
        0.113 * 1e9, -- DAO Airdrop
        'https://docs.arbitrum.foundation/airdrop-eligibility-distribution#distribution-post-aips-11-and-12'
    )
) AS t (date, event_type, amount, source)