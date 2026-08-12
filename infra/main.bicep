targetScope = 'subscription'

@minLength(1)
@maxLength(64)
@description('The azd environment name.')
param environmentName string

@metadata({
  azd: {
    type: 'location'
  }
})
@description('Primary Azure region for the deployment.')
param location string

@description('Optional override for the resource group name.')
param resourceGroupName string = ''

@description('Optional override for the Function App name.')
param functionAppName string = ''

@description('Optional override for the managed identity name.')
param managedIdentityName string = ''

@description('Optional override for the Application Insights resource name.')
param applicationInsightsName string = ''

@description('Optional override for the Log Analytics workspace name.')
param logAnalyticsName string = ''

@description('Optional override for the storage account name.')
param storageAccountName string = ''

@description('Tenant-specific naming prefix for Entra resources.')
param igaNamePrefix string = 'iga-${environmentName}'

@description('Dedicated access package catalog name. Leave empty to derive from the naming prefix.')
param igaCatalogDisplayName string = ''

@description('Comma-separated solution IDs to enable directly.')
param igaSolutionIds string = ''

@description('Comma-separated profile IDs to expand into solution IDs.')
param igaProfileIds string = 'starter-core'

@description('NCRONTAB schedule used by the timer-triggered reconciler.')
param igaReconcileSchedule string = '0 */30 * * * *'

@description('NCRONTAB schedule used by the discovery timer.')
param igaDiscoverySchedule string = '0 10 2 * * *'

@description('Blob container name used for persistent state.')
param igaStateContainerName string = 'iga-state'

@description('Blob container name used for run reports.')
param igaReportsContainerName string = 'iga-reports'

@description('Days a discovered value can remain absent before it is flagged for retirement approval.')
param igaRetirementGraceDays string = '14'

@description('Comma-separated directory object IDs that should be assigned as owners to managed groups.')
param igaGroupOwnerObjectIds string = ''

@description('Comma-separated directory object IDs added idempotently to every secure administrative-tool allow-group. Existing members are never removed.')
param igaSecureAppBootstrapMemberObjectIds string = ''

@description('Comma-separated Entra user object IDs or UPNs added idempotently to every secure administrative-tool allow-group. Existing members are never removed.')
param igaSecureAppBootstrapIdentityReferences string = ''

@description('Whether to create a dedicated emergency/bootstrap group and assign it to every enabled restricted administrative-tool application.')
param igaEmergencyGroupEnabled string = 'false'

@description('Name segment used for the dedicated emergency/bootstrap group.')
param igaEmergencyGroupNameSegment string = 'emergency-bootstrap'

@description('Comma-separated Entra user object IDs or UPNs added idempotently to the emergency/bootstrap group.')
param igaEmergencyBootstrapIdentityReferences string = ''

@description('JSON array of explicitly enabled access-package policy configurations keyed by solutionId and templateId.')
param igaAccessPackagePolicyConfigJson string = '[]'

@description('JSON array of optional PIM for Groups configurations keyed by secure-app solutionId with explicit principals, approvers, and activation controls.')
param igaPimGroupConfigJson string = '[]'

@description('Description marker that causes an existing group to be excluded from automated management.')
param igaDoNotManageTag string = '[iga:do-not-manage]'

@description('Whether the post-provision hook should try to grant Graph app permissions to the managed identity.')
param igaAutoGrantGraphPermissions string = 'false'

@description('Whether the post-deploy hook should invoke the HTTP reconcile endpoint after application deployment.')
param igaRunPostdeployReconcile string = 'true'

@description('Whether to protect the resource group with a CanNotDelete lock. Disable before azd down.')
param igaEnableDeleteLock bool = true

@description('Comma-separated Logic App workflow scenario IDs to deploy.')
param igaLogicAppScenarioIds string = 'maintenance-webhook,daily-discovery-reconcile'

@description('Object ID of the local user for debugging role assignments.')
param principalId string = deployer().objectId

var tags = {
  'azd-env-name': environmentName
  'deployment-environment': environmentName
  'managed-by': 'azd'
  'provisioned-by': 'copilot-cli'
  solution: 'azd-entra-iga'
  workload: 'entra-iga'
}

var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))
var resolvedResourceGroupName = !empty(resourceGroupName) ? resourceGroupName : 'rg-${igaNamePrefix}-${resourceToken}'
var resolvedFunctionAppName = !empty(functionAppName) ? functionAppName : 'func-${resourceToken}'
var resolvedManagedIdentityName = !empty(managedIdentityName) ? managedIdentityName : 'id-${resourceToken}'
var resolvedStorageAccountName = !empty(storageAccountName) ? storageAccountName : take(replace('st${resourceToken}', '-', ''), 24)
var resolvedApplicationInsightsName = !empty(applicationInsightsName) ? applicationInsightsName : 'appi-${resourceToken}'
var resolvedLogAnalyticsName = !empty(logAnalyticsName) ? logAnalyticsName : 'log-${resourceToken}'
var resolvedCatalogDisplayName = !empty(igaCatalogDisplayName) ? igaCatalogDisplayName : '${igaNamePrefix}-catalog'
var deploymentStorageContainerName = 'app-package-${take(resolvedFunctionAppName, 32)}-${take(toLower(uniqueString(resolvedFunctionAppName, resourceToken)), 7)}'

resource rg 'Microsoft.Resources/resourceGroups@2025-04-01' = {
  name: resolvedResourceGroupName
  location: location
  tags: tags
}

module managedIdentity 'br/public:avm/res/managed-identity/user-assigned-identity:0.4.1' = {
  name: 'managedIdentity'
  scope: rg
  params: {
    name: resolvedManagedIdentityName
    location: location
    tags: tags
  }
}

module plan 'br/public:avm/res/web/serverfarm:0.1.1' = {
  name: 'functionPlan'
  scope: rg
  params: {
    name: 'plan-${resourceToken}'
    location: location
    reserved: true
    sku: {
      name: 'FC1'
      tier: 'FlexConsumption'
    }
    tags: tags
  }
}

module storage 'br/public:avm/res/storage/storage-account:0.8.3' = {
  name: 'storage'
  scope: rg
  params: {
    name: resolvedStorageAccountName
    location: location
    tags: tags
    allowBlobPublicAccess: false
    // azd Flex Consumption package deployment uploads to the backing storage account.
    // Keep shared key access enabled for compatibility with the current azd deploy flow.
    allowSharedKeyAccess: true
    minimumTlsVersion: 'TLS1_2'
    publicNetworkAccess: 'Enabled'
    networkAcls: {
      defaultAction: 'Allow'
      bypass: 'AzureServices'
    }
    blobServices: {
      containers: [
        {
          name: deploymentStorageContainerName
        }
        {
          name: igaStateContainerName
        }
        {
          name: igaReportsContainerName
        }
      ]
    }
  }
}

module storageConfig './app/storage-config.bicep' = {
  name: 'storageConfig'
  scope: rg
  params: {
    storageAccountName: storage.outputs.name
  }
}

module logAnalytics 'br/public:avm/res/operational-insights/workspace:0.11.1' = {
  name: 'logAnalytics'
  scope: rg
  params: {
    name: resolvedLogAnalyticsName
    location: location
    dataRetention: 30
    tags: tags
  }
}

module appInsights 'br/public:avm/res/insights/component:0.6.0' = {
  name: 'appInsights'
  scope: rg
  params: {
    name: resolvedApplicationInsightsName
    location: location
    tags: tags
    disableLocalAuth: true
    workspaceResourceId: logAnalytics.outputs.resourceId
  }
}

module api './app/api.bicep' = {
  name: 'reconciler'
  scope: rg
  params: {
    name: resolvedFunctionAppName
    location: location
    tags: tags
    applicationInsightsName: appInsights.outputs.name
    appServicePlanId: plan.outputs.resourceId
    storageAccountName: storage.outputs.name
    deploymentStorageContainerName: deploymentStorageContainerName
    identityId: managedIdentity.outputs.resourceId
    identityClientId: managedIdentity.outputs.clientId
    appSettings: {
      IGA_NAME_PREFIX: igaNamePrefix
      IGA_CATALOG_DISPLAY_NAME: resolvedCatalogDisplayName
      IGA_SOLUTION_IDS: igaSolutionIds
      IGA_PROFILE_IDS: igaProfileIds
      IGA_RECONCILE_SCHEDULE: igaReconcileSchedule
      IGA_AUTO_GRANT_GRAPH_PERMISSIONS: igaAutoGrantGraphPermissions
      IGA_RUN_POSTDEPLOY_RECONCILE: igaRunPostdeployReconcile
      IGA_MANAGED_IDENTITY_PRINCIPAL_ID: managedIdentity.outputs.principalId
      IGA_MANAGED_IDENTITY_CLIENT_ID: managedIdentity.outputs.clientId
      IGA_DISCOVERY_SCHEDULE: igaDiscoverySchedule
      IGA_MAINTENANCE_SCHEDULE: igaReconcileSchedule
      IGA_STATE_CONTAINER_NAME: igaStateContainerName
      IGA_REPORTS_CONTAINER_NAME: igaReportsContainerName
      IGA_RETIREMENT_GRACE_DAYS: igaRetirementGraceDays
      IGA_GROUP_OWNER_OBJECT_IDS: igaGroupOwnerObjectIds
      IGA_SECURE_APP_BOOTSTRAP_MEMBER_OBJECT_IDS: igaSecureAppBootstrapMemberObjectIds
      IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES: igaSecureAppBootstrapIdentityReferences
      IGA_EMERGENCY_GROUP_ENABLED: igaEmergencyGroupEnabled
      IGA_EMERGENCY_GROUP_NAME_SEGMENT: igaEmergencyGroupNameSegment
      IGA_EMERGENCY_BOOTSTRAP_IDENTITY_REFERENCES: igaEmergencyBootstrapIdentityReferences
      IGA_ACCESS_PACKAGE_POLICY_CONFIG_JSON: igaAccessPackagePolicyConfigJson
      IGA_PIM_GROUP_CONFIG_JSON: igaPimGroupConfigJson
      IGA_DO_NOT_MANAGE_TAG: igaDoNotManageTag
      DISCOVERY_TIMER_SCHEDULE: igaDiscoverySchedule
      TIMER_SCHEDULE: igaReconcileSchedule
    }
  }
}

module logicApps './app/logicapps.bicep' = {
  name: 'logicApps'
  scope: rg
  params: {
    location: location
    tags: tags
    functionAppName: api.outputs.SERVICE_API_NAME
    igaNamePrefix: igaNamePrefix
    workflowScenarioIds: igaLogicAppScenarioIds
  }
}

module rbac './app/rbac.bicep' = {
  name: 'rbac'
  scope: rg
  params: {
    storageAccountName: storage.outputs.name
    appInsightsName: appInsights.outputs.name
    managedIdentityPrincipalId: managedIdentity.outputs.principalId
    userIdentityPrincipalId: principalId
  }
}

module deleteLock './app/delete-lock.bicep' = if (igaEnableDeleteLock) {
  name: 'deleteLock'
  scope: rg
}

output AZURE_LOCATION string = location
output AZURE_RESOURCE_GROUP_NAME string = rg.name
output AZURE_FUNCTION_NAME string = api.outputs.SERVICE_API_NAME
output AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID string = managedIdentity.outputs.principalId
output AZURE_FUNCTION_STORAGE_ACCOUNT_NAME string = storage.outputs.name
output AZURE_FUNCTION_DEPLOYMENT_CONTAINER_NAME string = deploymentStorageContainerName
output IGA_CATALOG_DISPLAY_NAME string = resolvedCatalogDisplayName
output IGA_LOGICAPP_SCENARIO_IDS string = igaLogicAppScenarioIds
output IGA_MAINTENANCE_WEBHOOK_WORKFLOW_NAME string = logicApps.outputs.maintenanceWorkflowName
output IGA_DAILY_DISCOVERY_WORKFLOW_NAME string = logicApps.outputs.dailyDiscoveryWorkflowName
output IGA_NAME_PREFIX string = igaNamePrefix
