# Obtain DBT Manifest and partial_parse
aws s3 cp s3://artemis-internal/dbt-artifacts/dbt/manifest.json manifest.json
aws s3 cp s3://artemis-internal/dbt-artifacts/dbt/partial_parse.msgpack partial_parse.msgpack || true

changed_models=$(dbt ls --select state:modified+1 --resource-type model --state . --quiet --target prod)

echo "\nCHANGED MODELS:"
echo "$changed_models"
echo "\n"
echo "$changed_models" | while IFS= read -r model; do
    echo "SHOWING $model"
    dbt show --select "$model" --limit 10 || true
done