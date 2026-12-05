[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$StorageAccount,
    [Parameter(Mandatory)] [string]$ResourceGroup,
    [datetime]$Since = (Get-Date).AddHours(-1),
    [string]$Kubeconfig
)

# Storage public access may be disabled by policy, so snapshot evidence comes from
# Foundry component logs and Azure Monitor metrics. A direct blob listing is attempted last.

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\SnapshotBlob.psm1') -Force
$kubeArgs = @()
if ($Kubeconfig) { $kubeArgs += @('--kubeconfig', (Resolve-Path $Kubeconfig).Path) }
$sinceUtc = $Since.ToUniversalTime()
$sinceArg = '{0}s' -f [int][Math]::Ceiling(((Get-Date).ToUniversalTime() - $sinceUtc).TotalSeconds)

Write-Host "== Snapshot events since $($sinceUtc.ToString('u'))"
$pods = kubectl @kubeArgs get pods -n foundry-system -o name | Where-Object { $_ -match 'foundry-(node-agent|controller)' }
$events = foreach ($p in $pods) {
    kubectl @kubeArgs logs -n foundry-system $p --all-containers --since=$sinceArg 2>$null |
        Where-Object { $_ -match 'Operation=(SnapshotCapture|SnapshotRestore|RawBlock\w+|InitializeSnapshotStorage|AutoSuspendCandidate|AutoSuspendContinuation)' } |
        ForEach-Object {
            $j = $_ | ConvertFrom-Json
            $kv = @{}
            foreach ($m in [regex]::Matches($j.message, '(\w+)=([^\s]+)')) { $kv[$m.Groups[1].Value] = $m.Groups[2].Value }
            [pscustomobject]@{
                Time      = ([datetime]$j.timestamp).ToUniversalTime().ToString('HH:mm:ss')
                Source    = ($p -replace '^pod/foundry-', '' -replace '-[a-z0-9]+(-[a-z0-9]+)?$', '')
                Operation = $kv['Operation']
                Stage     = $kv['Stage']
                Outcome   = $kv['Outcome']
                SizeBytes = $kv['SizeBytes']
                SandboxId = $kv['SandboxId']
            }
        }
}
$events | Sort-Object Time | Format-Table -AutoSize | Out-String -Width 220 | Write-Host

Write-Host "== Blob transactions by API (Azure Monitor)"
$stId = az storage account show -g $ResourceGroup -n $StorageAccount --query id -o tsv
$metric = az monitor metrics list --resource "$stId/blobServices/default" --metric Transactions --dimension ApiName `
    --interval PT5M --aggregation Total --start-time $sinceUtc.ToString('yyyy-MM-ddTHH:mm:ssZ') -o json | ConvertFrom-Json
$metric.value.timeseries | ForEach-Object {
    $api = ($_.metadatavalues | Where-Object { $_.name.value -eq 'apiname' }).value
    $total = ($_.data | Measure-Object -Property total -Sum).Sum
    if ($total) { [pscustomobject]@{ ApiName = $api; Transactions = $total } }
} | Sort-Object Transactions -Descending | Format-Table -AutoSize | Out-String | Write-Host

Write-Host "== Blob listing (--auth-mode login)"
$containers = az storage container list --account-name $StorageAccount --auth-mode login -o json 2>$null
if ($LASTEXITCODE) {
    Write-Warning 'Blob data plane is not reachable from this machine (public network access disabled). Use the events and metrics above.'
    return
}
foreach ($c in ($containers | ConvertFrom-Json)) {
    $blobs = @(az storage blob list --account-name $StorageAccount --auth-mode login -c $c.name -o json | ConvertFrom-Json)
    Select-BlobModifiedSince -Blobs $blobs -SinceUtc $sinceUtc |
        ForEach-Object { [pscustomobject]@{ Container = $c.name; Name = $_.name; Size = $_.properties.contentLength; LastModified = $_.properties.lastModified } }
}
