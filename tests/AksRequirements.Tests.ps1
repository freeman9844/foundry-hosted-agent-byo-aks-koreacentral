BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\scripts\lib\AksRequirements.psm1') -Force
}

Describe 'Test-AksRequirement' {
    BeforeEach {
        $c = Get-Content (Join-Path $PSScriptRoot 'fixtures\aks-cluster.json') -Raw | ConvertFrom-Json
        $p = @(Get-Content (Join-Path $PSScriptRoot 'fixtures\aks-nodepools.json') -Raw | ConvertFrom-Json)
    }

    It 'passes all checks for compliant fixture' {
        (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }) | Should -BeNullOrEmpty
    }

    It 'fails only network policy check when policy is none' {
        $c.networkProfile.networkPolicy = 'none'
        (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }).Check | Should -Be @('NetworkPolicy')
    }

    It 'fails sandbox pool when workload runtime is OCIContainer' {
        ($p | Where-Object name -eq 'sandbox').workloadRuntime = 'OCIContainer'
        (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }).Check | Should -Be @('SandboxPool')
    }

    It 'fails node image older than katagen2-202608.14.0' {
        ($p | Where-Object name -eq 'sandbox').nodeImageVersion = 'AKSAzureLinux-V3katagen2-202607.01.0'
        (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }).Check | Should -Be @('NodeImage')
    }
}
