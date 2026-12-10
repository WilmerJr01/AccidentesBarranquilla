$checks = [ordered]@{
    "S3" = { aws s3api list-buckets }
    "IAM" = { aws iam list-users }
    "Lambda" = { aws lambda list-functions }
    "Glue" = { aws glue get-databases }
    "Athena" = { aws athena list-databases --catalog-name AwsDataCatalog }
    "Step Functions" = { aws stepfunctions list-state-machines }
    "Redshift" = { aws redshift describe-clusters }
    "Redshift Data API" = { aws redshift-data list-sessions}
}

foreach ($service in $checks.Keys) {
    Write-Host "Checking $service..."
    & $checks[$service] *> $null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "$service is working." -ForegroundColor Green
    } else {
        Write-Host "$service check failed: $_" -ForegroundColor Red
    }
}