{% macro get_token_transfers_filtered_v2(chain, transfers_table, limit_number=1000, blacklist=('')) %}
        with
            {% if chain == "solana" %}
                dex_swap_liquidity_pairs as (
                    select
                        t1.swap_from_mint as token_in,
                        t1.swap_to_mint as token_out,
                        sum(swap_from_amount_usd) as amount_in_usd
                    from {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t1
                    where (swap_from_amount_usd is not null and swap_to_amount_usd is not null)
                        and (swap_from_amount_usd > 0 and swap_to_amount_usd > 0)
                        and abs(
                            ln(coalesce(nullif(swap_from_amount_usd, 0), 1)) / ln(10)
                            - ln(coalesce(nullif(swap_to_amount_usd, 0), 1)) / ln(10)
                        )
                        < 1
                        group by token_in, token_out
                        order by amount_in_usd desc
                        limit {{ limit_number }}
                ),
                tokens as (
                    select distinct swap_from_mint as token
                    from {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    where lower(swap_from_mint) in (select lower(token_in) from dex_swap_liquidity_pairs)
                    union
                    select distinct swap_to_mint as token
                    from {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    where lower(swap_to_mint) in (select lower(token_out) from dex_swap_liquidity_pairs)
                )
            {% elif chain == "near" %}
                 dex_swap_liquidity_pairs as (
                    select distinct
                        token_in_contract as token_in,
                        token_out_contract as token_out,
                        sum(amount_in_usd) as amount_in_usd
                    from {{ source('NEAR_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    where (amount_in_usd is not null and amount_out_usd is not null)
                        and (amount_in_usd <> 0 and amount_out_usd <> 0) and
                        abs(
                            ln(coalesce(nullif(amount_in_usd, 0), 1)) / ln(10)
                            - ln(coalesce(nullif(amount_out_usd, 0), 1)) / ln(10)
                        )
                        < 1
                    group by token_in, token_out
                    order by amount_in_usd desc
                    limit {{ limit_number }}
                ),
                tokens as (
                    select distinct token_in_contract as token
                    from {{ source('NEAR_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    where lower(token_in_contract) in (select lower(token_in) from dex_swap_liquidity_pairs)
                    union
                    select distinct token_out_contract as token
                    from {{ source('NEAR_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    where lower(token_out_contract) in (select lower(token_out) from dex_swap_liquidity_pairs)
                )
            {% else %}
                dex_swap_liquidity_pairs as (-- all pairs with non-zero liquidity
                    select distinct
                        token_in,
                        token_out,
                        sum(amount_in_usd) as amount_in_usd
                    from
                    {% if chain == "arbitrum" %}
                        {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% elif chain == "base" %}
                        {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% elif chain == "ethereum" %}
                        {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% endif %}
                    where (amount_in_usd is not null and amount_out_usd is not null) and
                        (amount_in_usd > 0 and amount_out_usd > 0) and
                        abs(
                            ln(coalesce(nullif(amount_in_usd, 0), 1)) / ln(10)
                            - ln(coalesce(nullif(amount_out_usd, 0), 1)) / ln(10)
                        )
                        < 1
                    group by token_in, token_out
                    order by amount_in_usd desc
                    limit {{ limit_number }}
                ),
                tokens as (
                    select distinct token_in as token
                    from
                    {% if chain == "arbitrum" %}
                        {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% elif chain == "base" %}
                        {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% elif chain == "ethereum" %}
                        {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% endif %}
                    where lower(token_in) in (select lower(token_in) from dex_swap_liquidity_pairs)
                    union
                    select distinct token_out as token
                    from
                    {% if chain == "arbitrum" %}
                        {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% elif chain == "base" %}
                        {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% elif chain == "ethereum" %}
                        {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
                    {% endif %}
                    where lower(token_out) in (select lower(token_out) from dex_swap_liquidity_pairs)
                )
            {% endif %}
        select
            block_timestamp,
            block_number,
            tx_hash,
            index,
            token_address,
            from_address,
            to_address,
            amount,
            amount_usd
        from {{ transfers_table }}
        where amount_usd is not null
            and token_address in (select token from tokens)
            {% if blacklist is string %} and lower(token_address) != lower('{{ blacklist }}')
            {% elif blacklist | length > 1 %} and token_address not in {{ blacklist }} --make sure you pass in lower
            {% endif %}
            {% if is_incremental() %}
                and block_timestamp >= (
                    select dateadd('day', -3, max(block_timestamp))
                    from {{ this }}
                )
            {% endif %}
{% endmacro %}
