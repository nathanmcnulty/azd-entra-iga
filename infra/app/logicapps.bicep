param location string = resourceGroup().location
param tags object = {}
param functionAppName string
param igaNamePrefix string
param workflowScenarioIds string = 'maintenance-webhook,daily-discovery-reconcile'
param callerIdentityResourceId string
param functionAudience string
param stagedPilotMode bool = false

var workflowScenarios = loadJsonContent('../../src/config/workflow-scenarios.json').scenarios
var maintenanceScenario = workflowScenarios[0]
var discoveryScenario = workflowScenarios[1]
var requestedScenarioIds = [for item in split(workflowScenarioIds, ','): trim(item)]

var deployMaintenanceWebhook = contains(requestedScenarioIds, maintenanceScenario.id)
var deployDailyDiscovery = contains(requestedScenarioIds, discoveryScenario.id)
var functionBaseUrl = 'https://${functionAppName}.azurewebsites.net'
var maintenanceWorkflowName = take('${igaNamePrefix}-maintenance-webhook', 80)
var discoveryWorkflowName = take('${igaNamePrefix}-daily-discovery', 80)

resource maintenanceWorkflow 'Microsoft.Logic/workflows@2019-05-01' = if (deployMaintenanceWebhook) {
  name: maintenanceWorkflowName
  location: location
  tags: union(tags, {
    'iga-workflow-scenario': maintenanceScenario.id
  })
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${callerIdentityResourceId}': {}
    }
  }
  properties: {
    state: stagedPilotMode ? 'Disabled' : 'Enabled'
    definition: maintenanceScenario.definition
    parameters: {
      functionUrl: {
        value: functionBaseUrl
      }
      functionAudience: {
        value: functionAudience
      }
      functionCallerIdentityResourceId: {
        value: callerIdentityResourceId
      }
      solutionIds: {
        value: []
      }
    }
  }
}

resource discoveryWorkflow 'Microsoft.Logic/workflows@2019-05-01' = if (deployDailyDiscovery) {
  name: discoveryWorkflowName
  location: location
  tags: union(tags, {
    'iga-workflow-scenario': discoveryScenario.id
  })
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${callerIdentityResourceId}': {}
    }
  }
  properties: {
    state: stagedPilotMode ? 'Disabled' : 'Enabled'
    definition: discoveryScenario.definition
    parameters: {
      functionUrl: {
        value: functionBaseUrl
      }
      functionAudience: {
        value: functionAudience
      }
      functionCallerIdentityResourceId: {
        value: callerIdentityResourceId
      }
      solutionIds: {
        value: []
      }
    }
  }
}

output maintenanceWorkflowName string = deployMaintenanceWebhook ? maintenanceWorkflow.name : ''
output dailyDiscoveryWorkflowName string = deployDailyDiscovery ? discoveryWorkflow.name : ''
