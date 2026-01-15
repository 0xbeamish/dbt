{% macro get_forced_chain_ids_sql(chain_names_list) %}
    {#-
        Returns SQL subquery for forced chain IDs based on human-readable chain names.

        This macro centralizes the logic for mapping human-readable chain names (e.g., "ethereum", "kaia")
        to artemis_chain_id values by querying the gold_chains_metadata table.

        Args:
            chain_names_list: List of lowercase chain names (e.g., ["ethereum", "kaia"])

        Returns:
            SELECT statement returning artemis_chain_id values
            If list is empty, returns: SELECT NULL::VARCHAR AS artemis_chain_id WHERE FALSE

        Usage:
            -- In forced_chain_ids CTE:
            forced_chain_ids as (
                {{ get_forced_chain_ids_sql(force_full_chains) }}
            )

            -- In WHERE clause with IN:
            OR artemis_chain_id IN ({{ get_forced_chain_ids_sql(force_full_chains) }})

        Example Output (when chain_names_list = ["ethereum", "kaia"]):
            SELECT DISTINCT artemis_chain_id
            FROM {{ ref('gold_chains_metadata')}}
            WHERE lower(chain) IN ('ethereum','kaia')
    -#}
    {% if chain_names_list|length > 0 %}
        SELECT DISTINCT artemis_chain_id
        FROM {{ ref('gold_chains_metadata')}}
        WHERE lower(chain) IN ({{ "'" + (chain_names_list | map('lower') | list | join("','")) + "'" }})
    {% else %}
        SELECT NULL::VARCHAR AS artemis_chain_id WHERE FALSE
    {% endif %}
{% endmacro %}
