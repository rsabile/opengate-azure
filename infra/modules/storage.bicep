// ============================================================================
// Storage Account + Azure File Share
// For storing GATE simulation results and benchmarks
// ============================================================================

@description('Location for the storage account')
param location string

@description('Name of the storage account')
param storageAccountName string

@description('Name of the file share')
param fileShareName string

@description('File share quota in GB')
param fileShareQuotaGB int = 100

// Storage Account
resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageAccountName
  location: location
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  tags: {
    SecurityControl: 'Ignore'
  }
  properties: {
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    allowBlobPublicAccess: false
    networkAcls: {
      defaultAction: 'Allow' // Batch nodes need access; restrict further with VNet if needed
    }
  }
}

// File Service
resource fileService 'Microsoft.Storage/storageAccounts/fileServices@2023-05-01' = {
  parent: storageAccount
  name: 'default'
}

// File Share for results and benchmarks
resource fileShareResults 'Microsoft.Storage/storageAccounts/fileServices/shares@2023-05-01' = {
  parent: fileService
  name: fileShareName
  properties: {
    shareQuota: fileShareQuotaGB
    accessTier: 'TransactionOptimized'
  }
}

// File Share for input macros
resource fileShareInput 'Microsoft.Storage/storageAccounts/fileServices/shares@2023-05-01' = {
  parent: fileService
  name: 'gate-input'
  properties: {
    shareQuota: 10
    accessTier: 'TransactionOptimized'
  }
}

// File Share for benchmarks
resource fileShareBenchmarks 'Microsoft.Storage/storageAccounts/fileServices/shares@2023-05-01' = {
  parent: fileService
  name: 'gate-benchmarks'
  properties: {
    shareQuota: fileShareQuotaGB
    accessTier: 'TransactionOptimized'
  }
}

output storageAccountName string = storageAccount.name
output storageAccountId string = storageAccount.id
