param location string = resourceGroup().location
param tags object = {}
param logAnalyticsWorkspaceId string
param actionGroupIds array = []
param evaluationFrequency string = 'PT5M'
param windowSize string = 'PT15M'
@minValue(0)
@maxValue(4)
param severity int = 2
param failedRunThreshold int = 1
param staleLeaseThreshold int = 3
param authorizationWarningThreshold int = 3
param unresolvedBootstrapThreshold int = 1
param pendingRetirementThreshold int = 1
param largeMembershipChangeThreshold int = 25
param blockedImpactThreshold int = 1
param approvedRetirementThreshold int = 1

var healthProjection = '''
AppTraces
| where Message startswith "IgaReconciliationHealth "
| extend Health = parse_json(substring(Message, strlen("IgaReconciliationHealth ")))
'''

resource failedRunAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
  name: 'iga-reconciliation-failed-or-partial'
  location: location
  tags: tags
  properties: {
    displayName: 'IGA reconciliation failed or partially failed'
    description: 'Detects failed and partial Entra IGA reconciliation runs.'
    enabled: true
    severity: severity
    evaluationFrequency: evaluationFrequency
    windowSize: windowSize
    scopes: [logAnalyticsWorkspaceId]
    autoMitigate: true
    criteria: {
      allOf: [{
        query: '${healthProjection}| where tostring(Health.status) in ("failed", "partial-failure")'
        timeAggregation: 'Count'
        operator: 'GreaterThanOrEqual'
        threshold: failedRunThreshold
        failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 }
      }]
    }
    actions: { actionGroups: actionGroupIds }
  }
}

resource staleLeaseAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
  name: 'iga-reconciliation-stale-lease'
  location: location
  tags: tags
  properties: {
    displayName: 'IGA reconciliation lease repeatedly held'
    description: 'Detects repeated concurrent-run skips that can indicate a stale reconciliation lease.'
    enabled: true
    severity: severity
    evaluationFrequency: evaluationFrequency
    windowSize: windowSize
    scopes: [logAnalyticsWorkspaceId]
    autoMitigate: true
    criteria: { allOf: [{ query: '${healthProjection}| where tobool(Health.lockSkipped)', timeAggregation: 'Count', operator: 'GreaterThanOrEqual', threshold: staleLeaseThreshold, failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 } }] }
    actions: { actionGroups: actionGroupIds }
  }
}

resource authorizationWarningAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
  name: 'iga-reconciliation-authorization-warnings'
  location: location
  tags: tags
  properties: {
    displayName: 'IGA repeated authorization or capability warnings'
    description: 'Detects repeated authorization, capability, or unavailable Graph source warnings.'
    enabled: true
    severity: severity
    evaluationFrequency: evaluationFrequency
    windowSize: windowSize
    scopes: [logAnalyticsWorkspaceId]
    autoMitigate: true
    criteria: { allOf: [{ query: '${healthProjection}| where toint(Health.authorizationWarningCount) > 0 | summarize WarningCount=sum(toint(Health.authorizationWarningCount))', timeAggregation: 'Maximum', metricMeasureColumn: 'WarningCount', operator: 'GreaterThanOrEqual', threshold: authorizationWarningThreshold, failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 } }] }
    actions: { actionGroups: actionGroupIds }
  }
}

resource unresolvedBootstrapAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
  name: 'iga-reconciliation-unresolved-bootstrap'
  location: location
  tags: tags
  properties: {
    displayName: 'IGA unresolved bootstrap identities'
    description: 'Detects configured bootstrap identities that could not be added to managed groups.'
    enabled: true
    severity: severity
    evaluationFrequency: evaluationFrequency
    windowSize: windowSize
    scopes: [logAnalyticsWorkspaceId]
    autoMitigate: true
    criteria: { allOf: [{ query: '${healthProjection}| summarize Unresolved=max(toint(Health.unresolvedBootstrapCount))', timeAggregation: 'Maximum', metricMeasureColumn: 'Unresolved', operator: 'GreaterThanOrEqual', threshold: unresolvedBootstrapThreshold, failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 } }] }
    actions: { actionGroups: actionGroupIds }
  }
}

resource pendingRetirementAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
  name: 'iga-reconciliation-pending-retirement'
  location: location
  tags: tags
  properties: {
    displayName: 'IGA objects pending retirement beyond grace'
    description: 'Detects discovered objects awaiting retirement approval after the configured grace period.'
    enabled: true
    severity: severity
    evaluationFrequency: evaluationFrequency
    windowSize: windowSize
    scopes: [logAnalyticsWorkspaceId]
    autoMitigate: true
    criteria: { allOf: [{ query: '${healthProjection}| summarize Pending=max(toint(Health.pendingRetirementCount))', timeAggregation: 'Maximum', metricMeasureColumn: 'Pending', operator: 'GreaterThanOrEqual', threshold: pendingRetirementThreshold, failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 } }] }
    actions: { actionGroups: actionGroupIds }
  }
}

resource largeMembershipChangeAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
  name: 'iga-reconciliation-large-membership-change'
  location: location
  tags: tags
  properties: {
    displayName: 'IGA unexpectedly large membership change'
    description: 'Detects reconciliation runs with an unexpectedly large membership change for one target.'
    enabled: true
    severity: severity
    evaluationFrequency: evaluationFrequency
    windowSize: windowSize
    scopes: [logAnalyticsWorkspaceId]
    autoMitigate: true
    criteria: { allOf: [{ query: '${healthProjection}| summarize MembershipChanges=max(toint(Health.largestMembershipChange))', timeAggregation: 'Maximum', metricMeasureColumn: 'MembershipChanges', operator: 'GreaterThanOrEqual', threshold: largeMembershipChangeThreshold, failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 } }] }
    actions: { actionGroups: actionGroupIds }
  }
}

resource blockedImpactAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
    name: 'iga-reconciliation-impact-blocked'
    location: location
    tags: tags
    properties: {
      displayName: 'IGA reconciliation blocked by impact gate'
      description: 'Detects runs where projected mutations exceeded the configured safety thresholds.'
      enabled: true
      severity: severity
      evaluationFrequency: evaluationFrequency
      windowSize: windowSize
      scopes: [logAnalyticsWorkspaceId]
      autoMitigate: true
      criteria: { allOf: [{ query: '${healthProjection}| where tobool(Health.impactBlocked)', timeAggregation: 'Count', operator: 'GreaterThanOrEqual', threshold: blockedImpactThreshold, failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 } }] }
      actions: { actionGroups: actionGroupIds }
    }
}

resource approvedRetirementAlert 'Microsoft.Insights/scheduledQueryRules@2021-08-01' = {
    name: 'iga-reconciliation-approved-retirement'
    location: location
    tags: tags
    properties: {
      displayName: 'IGA approved retirement action executed'
      description: 'Detects explicit tombstone or delete retirement actions for operator review.'
      enabled: true
      severity: severity
      evaluationFrequency: evaluationFrequency
      windowSize: windowSize
      scopes: [logAnalyticsWorkspaceId]
      autoMitigate: false
      criteria: { allOf: [{ query: '${healthProjection}| summarize Approved=max(toint(Health.approvedRetirementCount))', timeAggregation: 'Maximum', metricMeasureColumn: 'Approved', operator: 'GreaterThanOrEqual', threshold: approvedRetirementThreshold, failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 } }] }
      actions: { actionGroups: actionGroupIds }
  }
}
