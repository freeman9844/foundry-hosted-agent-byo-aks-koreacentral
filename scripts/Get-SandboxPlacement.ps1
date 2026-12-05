[CmdletBinding()]
param(
    [string[]]$Namespace,
    [string]$Kubeconfig
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\SandboxPlacement.psm1') -Force

$kubeArgs = @()
if ($Kubeconfig) { $kubeArgs += @('--kubeconfig', (Resolve-Path $Kubeconfig).Path) }

$pods = (kubectl @kubeArgs get pods -A -o json | Out-String) | ConvertFrom-Json
if ($LASTEXITCODE) { throw 'kubectl get pods failed' }
$nodes = (kubectl @kubeArgs get nodes -o json | Out-String) | ConvertFrom-Json
if ($LASTEXITCODE) { throw 'kubectl get nodes failed' }

Get-SandboxPlacementReport -Pods $pods -Nodes $nodes -Namespace $Namespace |
    Format-Table Namespace, Pod, Node, RuntimeClass, NodeIsSandbox, NodeIsKata, Pass -AutoSize
