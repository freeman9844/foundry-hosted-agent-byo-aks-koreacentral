BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\scripts\lib\SandboxPlacement.psm1') -Force
    $pods = Get-Content (Join-Path $PSScriptRoot 'fixtures\pods.json') -Raw | ConvertFrom-Json
    $nodes = Get-Content (Join-Path $PSScriptRoot 'fixtures\nodes.json') -Raw | ConvertFrom-Json
    $r = Get-SandboxPlacementReport -Pods $pods -Nodes $nodes
}

Describe 'Get-SandboxPlacementReport' {
    It 'passes pod on kata sandbox node with kata runtime class' { ($r | Where-Object Pod -eq 'agent-ok').Pass | Should -BeTrue }
    It 'marks pod on non-sandbox node as fail' { ($r | Where-Object Pod -eq 'agent-on-system').Pass | Should -BeFalse }
    It 'marks runc runtime as fail' { ($r | Where-Object Pod -eq 'agent-runc').Pass | Should -BeFalse }
    It 'filters by namespace' { (Get-SandboxPlacementReport -Pods $pods -Nodes $nodes -Namespace 'proj-ns').Namespace | Select-Object -Unique | Should -Be 'proj-ns' }
    It 'reports pending pod without node as fail instead of throwing' {
        $pending = [pscustomobject]@{ items = @([pscustomobject]@{
            metadata = [pscustomobject]@{ name = 'agent-pending'; namespace = 'proj-ns' }
            spec     = [pscustomobject]@{ runtimeClassName = 'kata-vm-isolation' } }) }
        $p = Get-SandboxPlacementReport -Pods $pending -Nodes $nodes
        $p.Pod | Should -Be 'agent-pending'
        $p.Pass | Should -BeFalse
    }
}
