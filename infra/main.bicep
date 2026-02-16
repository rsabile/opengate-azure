// ============================================================================
// Azure Batch + OpenGATE Docker Infrastructure
// Deploys: Storage Account, File Share, Batch Account, Batch Pool (Docker)
// ============================================================================

@description('Location for all resources')
param location string = resourceGroup().location

@description('Unique suffix for resource names')
param uniqueSuffix string = uniqueString(resourceGroup().id)

@description('Name prefix for all resources')
param namePrefix string = 'opengate'

@description('Batch pool VM size')
@allowed([
  'Standard_D2s_v3'
  'Standard_D4s_v3'
  'Standard_D8s_v3'
  'Standard_F4s_v2'
  'Standard_F8s_v2'
])
param vmSize string = 'Standard_D4s_v3'

@description('Number of dedicated nodes in the Batch pool')
param dedicatedNodeCount int = 2

@description('Number of low-priority (Spot) nodes in the Batch pool')
param lowPriorityNodeCount int = 0

@description('OpenGATE Docker image to use')
param gateDockerImage string = 'opengatecollaboration/gate:9.2-docker'

@description('File share name for results and benchmarks')
param fileShareName string = 'gate-results'

@description('File share quota in GB')
param fileShareQuotaGB int = 100

@description('ACR SKU tier')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param acrSku string = 'Basic'

// ============================================================================
// Azure Container Registry
// ============================================================================
module acr 'modules/acr.bicep' = {
  name: 'acrDeployment'
  params: {
    location: location
    acrName: '${namePrefix}acr${uniqueSuffix}'
    acrSku: acrSku
  }
}

// ============================================================================
// Storage Account + File Share
// ============================================================================
module storage 'modules/storage.bicep' = {
  name: 'storageDeployment'
  params: {
    location: location
    storageAccountName: '${namePrefix}st${uniqueSuffix}'
    fileShareName: fileShareName
    fileShareQuotaGB: fileShareQuotaGB
  }
}

// ============================================================================
// Batch Account + Pool
// ============================================================================
module batch 'modules/batch.bicep' = {
  name: 'batchDeployment'
  params: {
    location: location
    batchAccountName: '${namePrefix}ba${uniqueSuffix}'
    poolName: 'opengate-pool'
    vmSize: vmSize
    dedicatedNodeCount: dedicatedNodeCount
    lowPriorityNodeCount: lowPriorityNodeCount
    gateDockerImage: gateDockerImage
    storageAccountName: storage.outputs.storageAccountName
    storageAccountId: storage.outputs.storageAccountId
    fileShareName: fileShareName
    acrLoginServer: acr.outputs.acrLoginServer
    acrName: acr.outputs.acrName
  }
}

// ============================================================================
// Outputs
// ============================================================================
output storageAccountName string = storage.outputs.storageAccountName
output storageAccountId string = storage.outputs.storageAccountId
output fileShareName string = fileShareName
output batchAccountName string = batch.outputs.batchAccountName
output batchAccountEndpoint string = batch.outputs.batchAccountEndpoint
output poolName string = batch.outputs.poolName
output acrLoginServer string = acr.outputs.acrLoginServer
output acrName string = acr.outputs.acrName
