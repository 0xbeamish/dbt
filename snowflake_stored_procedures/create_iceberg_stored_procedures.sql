-- Iceberg stored procedures for dbt pre-hooks.
-- Run these directly in Snowflake (Snowsight / `snow sql`) to create or update.
-- The dbt macros in macros/refresh_iceberg_table.sql call these via CALL statements.

-- Stored procedure: create_iceberg_table_sp
-- Creates an iceberg table if it doesn't exist, using the latest metadata file from the stage.
-- Usage: CALL PC_DBT_DB.PROD.create_iceberg_table_sp('table_name', 'PC_DBT_DB', 'PROD');
CREATE OR REPLACE PROCEDURE PC_DBT_DB.PROD.create_iceberg_table_sp(
    iceberg_table_name VARCHAR,
    db_name VARCHAR,
    schema_name VARCHAR
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    metadata_path VARCHAR;
    create_sql VARCHAR;
BEGIN
    SELECT relative_path
    INTO :metadata_path
    FROM DIRECTORY(@artemis_bigquery_us_iceberg_stage)
    WHERE relative_path LIKE '%/' || :iceberg_table_name || '/metadata/%.metadata.json'
    ORDER BY last_modified DESC
    LIMIT 1;
    IF (metadata_path IS NULL) THEN
        RETURN 'No metadata file found for: ' || :iceberg_table_name;
    END IF;
    create_sql := 'CREATE ICEBERG TABLE IF NOT EXISTS ' || :db_name || '.' || :schema_name || '.' || :iceberg_table_name
        || ' CATALOG=''ARTEMIS_BIGQUERY_US_CATALOG_INTEGRATION'''
        || ' EXTERNAL_VOLUME=''artemis_biglake_us_external_volume'''
        || ' BASE_LOCATION='''''
        || ' METADATA_FILE_PATH=''' || :metadata_path || '''';
    EXECUTE IMMEDIATE :create_sql;
    RETURN 'Created iceberg table: ' || :iceberg_table_name;
END;
$$;

-- Stored procedure: refresh_iceberg_table_sp
-- Refreshes an iceberg table to the latest metadata file from the stage.
-- Usage: CALL PC_DBT_DB.PROD.refresh_iceberg_table_sp('table_name', 'PC_DBT_DB', 'PROD');
CREATE OR REPLACE PROCEDURE PC_DBT_DB.PROD.refresh_iceberg_table_sp(
    iceberg_table_name VARCHAR,
    db_name VARCHAR,
    schema_name VARCHAR
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    metadata_path VARCHAR;
    full_table_name VARCHAR;
BEGIN
    SELECT relative_path
    INTO :metadata_path
    FROM DIRECTORY(@artemis_bigquery_us_iceberg_stage)
    WHERE relative_path LIKE '%/' || :iceberg_table_name || '/metadata/%.metadata.json'
    ORDER BY last_modified DESC
    LIMIT 1;
    IF (metadata_path IS NULL) THEN
        RETURN 'No metadata file found for: ' || :iceberg_table_name;
    END IF;
    full_table_name := :db_name || '.' || :schema_name || '.' || :iceberg_table_name;
    ALTER ICEBERG TABLE IDENTIFIER(:full_table_name) REFRESH :metadata_path;
    RETURN 'Refreshed iceberg table: ' || :iceberg_table_name;
END;
$$;
