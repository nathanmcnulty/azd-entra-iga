param location string = resourceGroup().location
param tags object = {}
param functionAppName string
param igaNamePrefix string
param workflowScenarioIds string = 'maintenance-webhook,daily-discovery-reconcile'

var workflowScenarios = loadJsonContent('../../src/config/workflow-scenarios.json').scenarios
var maintenanceScenario = workflowScenarios[0]
var discoveryScenario = workflowScenarios[1]
var requestedScenarioIds = [for item in split(workflowScenarioIds, ','): trim(item)]

var deployMaintenanceWebhook = contains(requestedScenarioIds, maintenanceScenario.id)
var deployDailyDiscovery = contains(requestedScenarioIds, discoveryScenario.id)
var functionBaseUrl = 'https://${functionAppName}.azurewebsites.net'
var maintenanceWorkflowName = take('${igaNamePrefix}-maintenance-webhook', 80)
var discoveryWorkflowName = take('${igaNamePrefix}-daily-discovery', 80)

resource functionApp 'Microsoft.Web/sites@2024-04-01' existing = {
  name: functionAppName
}

resource functionHost 'Microsoft.Web/sites/host@2024-04-01' existing = {
  parent: functionApp
  name: 'default'
}

var functionHostKeys = listKeys(functionHost.id, '2024-04-01')
var defaultFunctionKey = functionHostKeys.functionKeys.default

resource maintenanceWorkflow 'Microsoft.Logic/workflows@2019-05-01' = if (deployMaintenanceWebhook) {
  name: maintenanceWorkflowName
  location: location
  tags: union(tags, {
    'iga-workflow-scenario': maintenanceScenario.id
  })
  properties: {
    state: 'Enabled'
    definition: maintenanceScenario.definition
    parameters: {
      functionUrl: {
        value: functionBaseUrl
      }
      functionKey: {
        value: defaultFunctionKey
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
  properties: {
    state: 'Enabled'
    definition: discoveryScenario.definition
    parameters: {
      functionUrl: {
        value: functionBaseUrl
      }
      functionKey: {
        value: defaultFunctionKey
      }
      solutionIds: {
        value: []
      }
    }
  }
}

output maintenanceWorkflowName string = deployMaintenanceWebhook ? maintenanceWorkflow.name : ''
output dailyDiscoveryWorkflowName string = deployDailyDiscovery ? discoveryWorkflow.name : ''
