// ============================================================================
// Azure Batch Account + Pool with Docker (OpenGATE)
// Pool configured with container support for opengatecollaboration/gate image
// ============================================================================

@description('Location for the batch account')
param location string

@description('Name of the batch account')
param batchAccountName string

@description('Name of the batch pool')
param poolName string

@description('VM size for pool nodes')
param vmSize string

@description('Number of dedicated compute nodes')
param dedicatedNodeCount int

@description('Number of low-priority (Spot) compute nodes')
param lowPriorityNodeCount int

@description('OpenGATE Docker image')
param gateDockerImage string

@description('Storage account name for file share mount')
param storageAccountName string

@description('Storage account resource ID')
param storageAccountId string

@description('File share name for results')
param fileShareName string

@description('ACR login server (e.g., myacr.azurecr.io)')
param acrLoginServer string

@description('ACR name for credential lookup')
param acrName string

// Reference the existing storage account to get keys
resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: storageAccountName
}

// Reference ACR for registry credentials
resource containerRegistry 'Microsoft.ContainerRegistry/registries@2023-11-01-preview' existing = {
  name: acrName
}

// Batch Account
// Using BatchService pool allocation mode (default)
resource batchAccount 'Microsoft.Batch/batchAccounts@2024-07-01' = {
  name: batchAccountName
  location: location
  properties: {
    autoStorage: {
      storageAccountId: storageAccountId
    }
    poolAllocationMode: 'BatchService'
    publicNetworkAccess: 'Enabled'
  }
}

// Batch Pool with Docker container support
resource batchPool 'Microsoft.Batch/batchAccounts/pools@2024-07-01' = {
  parent: batchAccount
  name: poolName
  properties: {
    vmSize: vmSize
    // Scale settings
    scaleSettings: {
      fixedScale: {
        targetDedicatedNodes: dedicatedNodeCount
        targetLowPriorityNodes: lowPriorityNodeCount
        resizeTimeout: 'PT15M'
      }
    }
    // Container-enabled VM image (Ubuntu Server with Docker)
    deploymentConfiguration: {
      virtualMachineConfiguration: {
        imageReference: {
          publisher: 'microsoft-azure-batch'
          offer: 'ubuntu-server-container'
          sku: '20-04-lts'
          version: 'latest'
        }
        nodeAgentSkuId: 'batch.node.ubuntu 20.04'
        // Docker container configuration
        containerConfiguration: {
          type: 'DockerCompatible'
          containerImageNames: [
            gateDockerImage
          ]
          containerRegistries: [
            {
              registryServer: acrLoginServer
              username: containerRegistry.listCredentials().username
              password: containerRegistry.listCredentials().passwords[0].value
            }
          ]
        }
      }
    }
    // Mount Azure File Shares on each compute node
    // mountOptions with SMB 3.0 + ntlmssp are REQUIRED for Azure File Share mounts to work
    mountConfiguration: [
      {
        azureFileShareConfiguration: {
          accountName: storageAccountName
          accountKey: storageAccount.listKeys().keys[0].value
          azureFileUrl: 'https://${storageAccountName}.file.${environment().suffixes.storage}/${fileShareName}'
          relativeMountPath: 'results'
          mountOptions: '-o vers=3.0,dir_mode=0777,file_mode=0777,sec=ntlmssp'
        }
      }
      {
        azureFileShareConfiguration: {
          accountName: storageAccountName
          accountKey: storageAccount.listKeys().keys[0].value
          azureFileUrl: 'https://${storageAccountName}.file.${environment().suffixes.storage}/gate-input'
          relativeMountPath: 'input'
          mountOptions: '-o vers=3.0,dir_mode=0777,file_mode=0777,sec=ntlmssp'
        }
      }
      {
        azureFileShareConfiguration: {
          accountName: storageAccountName
          accountKey: storageAccount.listKeys().keys[0].value
          azureFileUrl: 'https://${storageAccountName}.file.${environment().suffixes.storage}/gate-benchmarks'
          relativeMountPath: 'benchmarks'
          mountOptions: '-o vers=3.0,dir_mode=0777,file_mode=0777,sec=ntlmssp'
        }
      }
    ]
    // Start task to verify Docker is ready and pull the GATE image
    startTask: {
      commandLine: '/bin/bash -c "docker pull ${gateDockerImage} && echo OpenGATE Docker image ready"'
      userIdentity: {
        autoUser: {
          scope: 'Pool'
          elevationLevel: 'Admin'
        }
      }
      maxTaskRetryCount: 3
      waitForSuccess: true
    }
    taskSlotsPerNode: 1
  }
}

output batchAccountName string = batchAccount.name
output batchAccountEndpoint string = batchAccount.properties.accountEndpoint
output poolName string = batchPool.name
