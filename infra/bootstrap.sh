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

crear_rol() {
    local role_name="$1" trust_policy="$2" permissions_policy="$3"
    if aws iam get-role --role-name "$role_name" > /dev/null 2>&1; then
        echo "El rol '$role_name' ya existe."
    else 
        echo "Creando el rol '$role_name'..."
        aws iam create-role --role-name "$role_name" --assume-role-policy-document "file://$trust_policy" > /dev/null
        echo "Rol '$role_name' creado exitosamente."
    fi
    aws iam put-role-policy --role-name "$role_name" --policy-name "$role_name-permissions" --policy-document "file://$permissions_policy"
    echo "Política de permisos para el rol '$role_name' aplicada exitosamente."
}

crear_bucket "$BUCKET_NAME"
for capa in "bronze" "silver" "gold"; do
    crear_base_glue "$capa"
done
crear_rol "rol-ingesta" "iam/ingesta-trust.json" "iam/ingesta-permission.json"
aws iam attach-role-policy --role-name "rol-ingesta" --policy-arn "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
echo "Política de logs adjunta a 'rol-ingesta'"