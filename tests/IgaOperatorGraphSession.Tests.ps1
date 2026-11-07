#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts/IgaOperatorGraphSession.ps1')
$tenant='22222222-2222-4222-8222-222222222222'
$actor='77777777-7777-4777-8777-777777777777'
$account='admin@example.test'
$script:checks=0
$script:mode='valid';$script:connected=$false;$script:connects=0;$script:reads=0
function New-TestToken {
    param([hashtable]$Changes=@{})
    $c=@{tid=$tenant;oid=$actor;aud='https://graph.microsoft.com';exp=[DateTimeOffset]::UtcNow.AddHours(1).ToUnixTimeSeconds();nbf=[DateTimeOffset]::UtcNow.AddMinutes(-1).ToUnixTimeSeconds();scp='AppRoleAssignment.ReadWrite.All Application.Read.All User.Read'}
    foreach($key in $Changes.Keys){$c[$key]=$Changes[$key]}
    $p=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($c|ConvertTo-Json -Compress))).TrimEnd('=').Replace('+','-').Replace('/','_')
    'fixture.'+$p+'.fixture'
}
function Get-MgContext {
    if($script:mode -eq 'ambient'){return [pscustomobject]@{ContextScope='CurrentUser';AuthType='Delegated';Environment='Global'}}
    if($script:connected){[pscustomobject]@{ContextScope=$(if($script:mode -eq 'wrong-context'){'CurrentUser'}else{'Process'});AuthType=$(if($script:mode -eq 'wrong-auth'){'AppOnly'}else{'UserProvidedAccessToken'});Environment=$(if($script:mode -eq 'wrong-cloud'){'USGov'}else{'Global'})}}
}
function Connect-MgGraph {
    param($AccessToken,[switch]$NoWelcome,$ClientTimeout,$ErrorAction)
    $script:connects++
    if($ClientTimeout -ne 30 -or -not $NoWelcome -or $AccessToken -isnot [securestring]){throw 'Unexpected connect contract'}
    if($script:mode -eq 'connect-error'){throw 'sensitive-provider-detail'}
    $script:connected=$true
}
function Invoke-MgGraphRequest {
    param($Method,$Uri,$OutputType,$ErrorAction)
    $script:reads++
    if($Method -cne 'GET' -or $Uri -cne '/v1.0/me?$select=id,userPrincipalName' -or $OutputType -cne 'Hashtable'){throw 'Unexpected Graph operation'}
    if($script:mode -eq 'probe-error'){throw 'sensitive-provider-detail'}
    if($script:mode -eq 'wrong-shape'){return @()}
    @{id=$(if($script:mode -eq 'wrong-probe-id'){$tenant}else{$actor});userPrincipalName=$(if($script:mode -eq 'wrong-probe-account'){'other@example.test'}else{$account})}
}
function Reset-Test {param([string]$Mode='valid')$script:mode=$Mode;$script:connected=$false;$script:connects=0;$script:reads=0}
function Invoke-TestSession {param([string]$Token=(New-TestToken),[string]$Account=$account,[string]$Actor=$actor)Connect-IgaOperatorGraphSession -AccessToken $Token -ExpectedTenantId $tenant -ExpectedOperatorObjectId $Actor -ExpectedOperatorAccount $Account}
function Assert-Rejected {
    param([scriptblock]$Action,[int]$Connects=0,[int]$Reads=0)
    $caught=$null
    try{& $Action}catch{$caught=$_}
    if($null -eq $caught -or $script:connects -ne $Connects -or $script:reads -ne $Reads -or $caught.Exception.Message -match 'sensitive-provider-detail|fixture\.') {throw "Fail-closed boundary differs: $script:mode;connects=$script:connects;reads=$script:reads"}
    $script:checks++
}
foreach($change in @(@{tid=$actor},@{oid=$tenant},@{aud='https://management.azure.com'},@{exp=0},@{nbf=[DateTimeOffset]::UtcNow.AddHours(1).ToUnixTimeSeconds()},@{scp='Application.Read.All User.Read'},@{scp='AppRoleAssignment.ReadWrite.All User.Read'},@{scp='AppRoleAssignment.ReadWrite.All Application.Read.All'},@{scp=''},@{exp='invalid'})){
    Reset-Test;$token=New-TestToken $change;Assert-Rejected {Invoke-TestSession -Token $token}
}
foreach($token in @('not-a-token','a.%%%.c','a.bnVsbA.c','a.W10.c')){Reset-Test;Assert-Rejected {Invoke-TestSession -Token $token}}
Reset-Test;Assert-Rejected {Invoke-TestSession -Account ''}
Reset-Test;Assert-Rejected {Invoke-TestSession -Actor ''}
Reset-Test;Assert-Rejected {Invoke-TestSession -Account 'not-a-upn'}
Reset-Test 'ambient';Assert-Rejected {Invoke-TestSession}
Reset-Test 'connect-error';Assert-Rejected {Invoke-TestSession} -Connects 1
foreach($mode in @('wrong-context','wrong-auth','wrong-cloud')){Reset-Test $mode;Assert-Rejected {Invoke-TestSession} -Connects 1}
foreach($mode in @('probe-error','wrong-shape','wrong-probe-id','wrong-probe-account')){Reset-Test $mode;Assert-Rejected {Invoke-TestSession} -Connects 1 -Reads 1}
Reset-Test;Invoke-TestSession
if($script:connects -ne 1 -or $script:reads -ne 1){throw 'Valid session boundary differs'};$script:checks++
foreach($readScope in @('Application.ReadWrite.All','Directory.Read.All','Directory.ReadWrite.All')){Reset-Test;Invoke-TestSession -Token (New-TestToken @{scp="AppRoleAssignment.ReadWrite.All $readScope User.Read.All"});$script:checks++}
Reset-Test;Invoke-TestSession -Account 'ADMIN@EXAMPLE.TEST';$script:checks++
Write-Output "IGA operator Graph session checks passed ($script:checks assertions; fixed GET probes only; no cloud operations)."
