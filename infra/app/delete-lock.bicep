param lockName string = 'protect-from-accidental-delete'
param notes string = 'Applied by azd-entra-iga to reduce accidental deletions during iterative deployment.'

resource resourceGroupLock 'Microsoft.Authorization/locks@2020-05-01' = {
  name: lockName
  properties: {
    level: 'CanNotDelete'
    notes: notes
  }
}
