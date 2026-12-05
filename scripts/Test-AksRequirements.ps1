#Requires -Version 7
<#
.SYNOPSIS
BYO AKS 요구사항을 만족하는지 읽기 전용으로 검사한다. 실패 항목이 있으면 exit 1.
#>
param(
    [Parameter(Mandatory)][string]$ResourceGroup,
    [Parameter(Mandatory)][string]$Name
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\AksRequirements.psm1') -Force

$cluster = az aks show -g $ResourceGroup -n $Name -o json --only-show-errors | ConvertFrom-Json
if (-not $cluster) { throw "az aks show failed for $ResourceGroup/$Name" }
$pools = @(az aks nodepool list -g $ResourceGroup --cluster-name $Name -o json --only-show-errors | ConvertFrom-Json)

$results = @(Test-AksRequirement -Cluster $cluster -NodePools $pools)
$results | Format-Table Check, Pass, Expected, Actual -AutoSize | Out-String -Width 220 | Write-Output

$failed = @($results | Where-Object { -not $_.Pass })
if ($failed.Count) {
    Write-Output "FAILED: $($failed.Check -join ', ')"
    exit 1
}
Write-Output 'All BYO AKS requirement checks passed.'
