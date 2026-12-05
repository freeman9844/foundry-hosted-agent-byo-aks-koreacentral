[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$ResourceGroup,
    [Parameter(Mandatory)] [string]$AppInsights,
    [int]$Minutes = 60,
    [string[]]$TraceId
)

$ErrorActionPreference = 'Stop'

function Invoke-AiQuery([string]$Query) {
    $r = az monitor app-insights query -g $ResourceGroup --app $AppInsights --analytics-query $Query -o json | ConvertFrom-Json
    $t = $r.tables[0]
    foreach ($row in $t.rows) {
        $o = [ordered]@{}
        for ($i = 0; $i -lt $t.columns.Count; $i++) { $o[$t.columns[$i].name] = $row[$i] }
        [pscustomobject]$o
    }
}

$filter = "timestamp > ago($($Minutes)m)"
if ($TraceId) { $filter += " and operation_Id in (" + (($TraceId | ForEach-Object { "'$_'" }) -join ',') + ")" }

Write-Host "== Item counts (last $Minutes min)"
Invoke-AiQuery "union requests, dependencies, traces, exceptions | where $filter | summarize Count=count() by itemType" |
    Format-Table -AutoSize | Out-String | Write-Host

Write-Host '== Latest 10 requests'
Invoke-AiQuery "requests | where $filter | top 10 by timestamp desc | project timestamp, name, resultCode, duration, operation_Id, cloud_RoleName" |
    Format-Table -AutoSize | Out-String -Width 220 | Write-Host

Write-Host '== Latest 10 dependencies'
Invoke-AiQuery "dependencies | where $filter | top 10 by timestamp desc | project timestamp, name, type, target, resultCode, duration, operation_Id" |
    Format-Table -AutoSize | Out-String -Width 220 | Write-Host
