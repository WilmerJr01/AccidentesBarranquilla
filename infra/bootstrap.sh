#!/usr/bin/env bash

set -euo pipefail

BUCKET_NAME="accidentes-lake"

crear_bucket() {
    local bucket_name="$1"
    if aws s3api head-bucket --bucket "$bucket_name" > /dev/null 2>&1; then
        echo "El bucket '$bucket_name' ya existe."
    else
        echo "Creando el bucket '$bucket_name'..."
        aws s3api create-bucket --bucket "$bucket_name" --region us-east-1 > /dev/null
        echo "Bucket '$bucket_name' creado exitosamente."
    fi
}

crear_base_glue() {
    local database_name="$1"
    if aws glue get-database --name "$database_name" > /dev/null 2>&1; then
        echo "La base de datos '$database_name' ya existe."
    else
        echo "Creando la base de datos '$database_name'..."
        aws glue create-database --database-input "{\"Name\": \"$database_name\"}" 
        echo "Base de datos '$database_name' creada exitosamente."
    fi
}

crear_bucket "$BUCKET_NAME"
for capa in "bronze" "silver" "gold"; do
    crear_base_glue "$capa"
done

