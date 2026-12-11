using './main.bicep'

// Para deploy manual. No pipeline, containerImage é passado pelo workflow com a tag do commit.
param prefix = 'webcicd'
param containerImage = 'ghcr.io/danielvasco29/azure-webapp-container-cicd:latest'
param planSku = 'B1'
param environmentName = 'dev'
param retentionInDays = 30
