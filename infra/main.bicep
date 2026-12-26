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

@description('Maximum projected mutating operations allowed in one non-plan reconciliation. Set to 0 for unlimited.')
param igaMaxMutationsPerRun string = '100'

@description('Maximum projected mutating operations allowed against one target in one non-plan reconciliation. Set to 0 for unlimited.')
param igaMaxMutationsPerTarget string = '25'

@allowed(['warn', 'fail', 'skip'])
@description('Behavior when an enabled Intune bridge source is unavailable.')
param igaIntuneBridgeFailurePolicy string = 'warn'

@allowed(['warn', 'fail', 'skip'])
@description('Behavior when an enabled Defender bridge source is unavailable.')
param igaDefenderBridgeFailurePolicy string = 'warn'

@description('Explicit retirement approvals as JSON objects with approvalToken and action (tombstone or delete).')
param igaRetirementApprovalsJson string = '[]'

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

@allowed(['true', 'false'])
@description('Keep all automatic reconciliation entry points inert during a staged pilot.')
param igaStagedPilotMode string = 'false'

@allowed(['true', 'false'])
@description('Allow authenticated callers to read a bounded notification projection of the already-produced latest report.')
param igaOperatorNotificationReadEnabled string = 'false'

@allowed(['true', 'false'])
@description('Emit the bounded operator summary after timer runs for optional Azure Monitor consumption.')
param igaOperatorSummaryTelemetryEnabled string = 'false'

@description('Token audience accepted by Function App authentication and requested by managed callers.')
param igaFunctionAuthAudience string = environment().resourceManager

@description('Client ID of the application that owns the accepted audience. The default is Azure Resource Manager.')
param igaFunctionAuthRegistrationClientId string = '797f4846-ba00-4fd7-ba43-dac1f8f63013'

@description('Whether the current azd deploying principal and Azure CLI public client are allowed to invoke postdeploy reconciliation.')
param igaAllowLocalPostdeployCaller bool = true

@description('Additional comma-separated client application IDs permitted to invoke the Function.')
param igaFunctionAuthAdditionalClientIds string = ''

@description('Additional comma-separated principal object IDs permitted to invoke the Function.')
param igaFunctionAuthAdditionalPrincipalIds string = ''

@description('Whether operational reconciliation alert rules are deployed.')
param igaMonitoringAlertsEnabled bool = true

@description('Comma-separated Azure Monitor action group resource IDs. Empty deploys alerts without notifications.')
param igaMonitoringActionGroupIds string = ''

@description('ISO 8601 evaluation frequency for reconciliation alert rules.')
param igaMonitoringEvaluationFrequency string = 'PT5M'

@description('ISO 8601 lookback window for reconciliation alert rules.')
param igaMonitoringWindowSize string = 'PT15M'

@description('Azure Monitor severity used by reconciliation alert rules, from 0 (critical) to 4 (verbose).')
@minValue(0)
@maxValue(4)
param igaMonitoringSeverity int = 2

@description('Minimum failed or partial reconciliations in the alert window.')
param igaFailedRunAlertThreshold int = 1

@description('Minimum concurrent-run skips in the alert window, indicating a possibly stale lease.')
param igaStaleLeaseAlertThreshold int = 3

@description('Minimum authorization or capability warnings in the alert window.')
param igaAuthorizationWarningAlertThreshold int = 3

@description('Minimum unresolved bootstrap identities in a reconciliation summary.')
param igaUnresolvedBootstrapAlertThreshold int = 1

@description('Minimum objects pending retirement beyond the configured grace period.')
param igaPendingRetirementAlertThreshold int = 1

@description('Membership mutations in a run that are considered unexpectedly large.')
param igaLargeMembershipChangeAlertThreshold int = 25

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
var resolvedLogicAppIdentityName = 'id-${take(resourceToken, 54)}-logic'
var resolvedStorageAccountName = !empty(storageAccountName) ? storageAccountName : take(replace('st${resourceToken}', '-', ''), 24)
var resolvedApplicationInsightsName = !empty(applicationInsightsName) ? applicationInsightsName : 'appi-${resourceToken}'
var resolvedLogAnalyticsName = !empty(logAnalyticsName) ? logAnalyticsName : 'log-${resourceToken}'
var resolvedCatalogDisplayName = !empty(igaCatalogDisplayName) ? igaCatalogDisplayName : '${igaNamePrefix}-catalog'
var deploymentStorageContainerName = 'app-package-${take(resolvedFunctionAppName, 32)}-${take(toLower(uniqueString(resolvedFunctionAppName, resourceToken)), 7)}'
var azureCliClientId = '04b07795-8ddb-461a-bbee-02f9e1bf7b46'
var additionalAuthClientIdCandidates = [for item in split(igaFunctionAuthAdditionalClientIds, ','): trim(item)]
var additionalAuthPrincipalIdCandidates = [for item in split(igaFunctionAuthAdditionalPrincipalIds, ','): trim(item)]
var actionGroupIdCandidates = [for item in split(igaMonitoringActionGroupIds, ','): trim(item)]
var additionalAuthClientIds = filter(additionalAuthClientIdCandidates, item => !empty(item))
var additionalAuthPrincipalIds = filter(additionalAuthPrincipalIdCandidates, item => !empty(item))
var actionGroupIds = filter(actionGroupIdCandidates, item => !empty(item))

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

// Read the tenant of the same UAMI attached to the Function.
resource workerIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = {
  scope: rg
  name: resolvedManagedIdentityName
}

module logicAppIdentity 'br/public:avm/res/managed-identity/user-assigned-identity:0.4.1' = {
  name: 'logicAppIdentity'
  scope: rg
  params: {
    name: resolvedLogicAppIdentityName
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
    tenantId: tenant().tenantId
    authAudience: igaFunctionAuthAudience
    authRegistrationClientId: igaFunctionAuthRegistrationClientId
    allowedClientApplicationIds: union([
      logicAppIdentity.outputs.clientId
    ], igaAllowLocalPostdeployCaller ? [azureCliClientId] : [], additionalAuthClientIds)
    allowedPrincipalIds: union([
      logicAppIdentity.outputs.principalId
    ], igaAllowLocalPostdeployCaller ? [principalId] : [], additionalAuthPrincipalIds)
    appSettings: {
      IGA_NAME_PREFIX: igaNamePrefix
      IGA_CATALOG_DISPLAY_NAME: resolvedCatalogDisplayName
      IGA_SOLUTION_IDS: igaSolutionIds
      IGA_PROFILE_IDS: igaProfileIds
      IGA_RECONCILE_SCHEDULE: igaReconcileSchedule
      IGA_AUTO_GRANT_GRAPH_PERMISSIONS: igaAutoGrantGraphPermissions
      IGA_RUN_POSTDEPLOY_RECONCILE: igaRunPostdeployReconcile
      IGA_STAGED_PILOT_MODE: igaStagedPilotMode
      IGA_OPERATOR_NOTIFICATION_READ_ENABLED: igaOperatorNotificationReadEnabled
      IGA_OPERATOR_SUMMARY_TELEMETRY_ENABLED: igaOperatorSummaryTelemetryEnabled
      IGA_FUNCTION_AUTH_AUDIENCE: igaFunctionAuthAudience
      IGA_MANAGED_IDENTITY_PRINCIPAL_ID: managedIdentity.outputs.principalId
      IGA_MANAGED_IDENTITY_CLIENT_ID: managedIdentity.outputs.clientId
      IGA_MANAGED_IDENTITY_TENANT_ID: workerIdentity.properties.tenantId
      IGA_DISCOVERY_SCHEDULE: igaDiscoverySchedule
      IGA_MAINTENANCE_SCHEDULE: igaReconcileSchedule
      IGA_STATE_CONTAINER_NAME: igaStateContainerName
      IGA_REPORTS_CONTAINER_NAME: igaReportsContainerName
      IGA_RETIREMENT_GRACE_DAYS: igaRetirementGraceDays
      IGA_MAX_MUTATIONS_PER_RUN: igaMaxMutationsPerRun
      IGA_MAX_MUTATIONS_PER_TARGET: igaMaxMutationsPerTarget
      IGA_INTUNE_BRIDGE_FAILURE_POLICY: igaIntuneBridgeFailurePolicy
      IGA_DEFENDER_BRIDGE_FAILURE_POLICY: igaDefenderBridgeFailurePolicy
      IGA_RETIREMENT_APPROVALS_JSON: igaRetirementApprovalsJson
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
      'AzureWebJobs.reconcileTimer.Disabled': igaStagedPilotMode
      'AzureWebJobs.discoveryTimer.Disabled': igaStagedPilotMode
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
    callerIdentityResourceId: logicAppIdentity.outputs.resourceId
    functionAudience: igaFunctionAuthAudience
    stagedPilotMode: igaStagedPilotMode == 'true'
  }
}

module monitoring './app/monitoring.bicep' = if (igaMonitoringAlertsEnabled) {
  name: 'monitoring'
  scope: rg
  params: {
    location: location
    tags: tags
    logAnalyticsWorkspaceId: logAnalytics.outputs.resourceId
    actionGroupIds: actionGroupIds
    evaluationFrequency: igaMonitoringEvaluationFrequency
    windowSize: igaMonitoringWindowSize
    severity: igaMonitoringSeverity
    failedRunThreshold: igaFailedRunAlertThreshold
    staleLeaseThreshold: igaStaleLeaseAlertThreshold
    authorizationWarningThreshold: igaAuthorizationWarningAlertThreshold
    unresolvedBootstrapThreshold: igaUnresolvedBootstrapAlertThreshold
    pendingRetirementThreshold: igaPendingRetirementAlertThreshold
    largeMembershipChangeThreshold: igaLargeMembershipChangeAlertThreshold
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
output IGA_FUNCTION_AUTH_AUDIENCE string = igaFunctionAuthAudience
output IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER bool = igaAllowLocalPostdeployCaller
output IGA_LOGICAPP_CALLER_IDENTITY_PRINCIPAL_ID string = logicAppIdentity.outputs.principalId
output AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID string = managedIdentity.outputs.principalId
output AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID string = managedIdentity.outputs.resourceId
output AZURE_FUNCTION_STORAGE_ACCOUNT_NAME string = storage.outputs.name
output AZURE_FUNCTION_DEPLOYMENT_CONTAINER_NAME string = deploymentStorageContainerName
output IGA_CATALOG_DISPLAY_NAME string = resolvedCatalogDisplayName
output IGA_LOGICAPP_SCENARIO_IDS string = igaLogicAppScenarioIds
output IGA_MAINTENANCE_WEBHOOK_WORKFLOW_NAME string = logicApps.outputs.maintenanceWorkflowName
output IGA_DAILY_DISCOVERY_WORKFLOW_NAME string = logicApps.outputs.dailyDiscoveryWorkflowName
output IGA_NAME_PREFIX string = igaNamePrefix
