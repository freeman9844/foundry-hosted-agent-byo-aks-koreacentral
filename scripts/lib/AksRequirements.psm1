$script:MinKubernetesVersion = [version]'1.31'
$script:MinKataImage = [version]'202608.14.0'
$script:SandboxLabel = 'agents.ai.azure.com/sandbox-node'

function Get-KataImageVersion {
    param([string]$NodeImageVersion)
    if ($NodeImageVersion -match 'katagen2-(\d{6}\.\d+\.\d+)') { return [version]$Matches[1] }
    $null
}

function New-Check {
    param([string]$Check, [string]$Expected, [string]$Actual, [bool]$Pass)
    [pscustomobject]@{ Check = $Check; Expected = $Expected; Actual = $Actual; Pass = $Pass }
}

function Test-AksRequirement {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$Cluster,
        [Parameter(Mandatory)][psobject[]]$NodePools
    )

    $k8s = if ($Cluster.currentKubernetesVersion) { $Cluster.currentKubernetesVersion } else { $Cluster.kubernetesVersion }
    New-Check 'KubernetesVersion' ">= $script:MinKubernetesVersion" $k8s ([version]$k8s -ge $script:MinKubernetesVersion)

    $sku = $Cluster.sku.name
    New-Check 'Sku' 'not Automatic' $sku ($sku -ne 'Automatic')

    $np = $Cluster.networkProfile
    $hasPodSubnet = @($NodePools | Where-Object { $_.podSubnetId }).Count -gt 0
    New-Check 'NetworkPlugin' 'azure + overlay or pod subnet' "$($np.networkPlugin)/$($np.networkPluginMode)" `
        ($np.networkPlugin -eq 'azure' -and ($np.networkPluginMode -eq 'overlay' -or $hasPodSubnet))

    $policy = $np.networkPolicy
    New-Check 'NetworkPolicy' 'azure, calico or cilium' "$policy" (-not [string]::IsNullOrEmpty($policy) -and $policy -ne 'none')

    $idType = $Cluster.identity.type
    New-Check 'Identity' 'SystemAssigned or UserAssigned' "$idType" ($idType -in 'SystemAssigned', 'UserAssigned')

    $oidc = [bool]$Cluster.oidcIssuerProfile.enabled
    New-Check 'OidcIssuer' 'enabled' "$oidc" $oidc

    $wi = [bool]$Cluster.securityProfile.workloadIdentity.enabled
    New-Check 'WorkloadIdentity' 'enabled' "$wi" $wi

    $systemPools = @($NodePools | Where-Object mode -eq 'System')
    New-Check 'SystemPool' '>= 1 System pool' "$($systemPools.Count)" ($systemPools.Count -ge 1)

    $sandbox = @($NodePools | Where-Object {
            $_.nodeLabels -and $_.nodeLabels.$script:SandboxLabel -eq 'true'
        }) + @($NodePools | Where-Object name -eq 'sandbox') | Select-Object -First 1
    if ($sandbox) {
        $sandboxOk = $sandbox.mode -eq 'User' -and $sandbox.osSku -eq 'AzureLinux' -and
            $sandbox.workloadRuntime -eq 'KataVmIsolation' -and $sandbox.count -ge 1 -and
            $sandbox.nodeLabels -and $sandbox.nodeLabels.$script:SandboxLabel -eq 'true'
        $label = if ($sandbox.nodeLabels) { $sandbox.nodeLabels.$script:SandboxLabel } else { '' }
        New-Check 'SandboxPool' 'User/AzureLinux/KataVmIsolation/count>=1/label' `
            "$($sandbox.name): $($sandbox.mode)/$($sandbox.osSku)/$($sandbox.workloadRuntime)/$($sandbox.count)/$label" ([bool]$sandboxOk)
    } else {
        New-Check 'SandboxPool' 'User/AzureLinux/KataVmIsolation/count>=1/label' 'not found' $false
    }

    $poolState = if ($sandbox) { $sandbox.provisioningState } else { 'n/a' }
    New-Check 'ProvisioningState' 'cluster and sandbox pool Succeeded' "$($Cluster.provisioningState)/$poolState" `
        ($Cluster.provisioningState -eq 'Succeeded' -and $poolState -eq 'Succeeded')

    $image = if ($sandbox) { $sandbox.nodeImageVersion } else { '' }
    $imageVersion = Get-KataImageVersion $image
    New-Check 'NodeImage' "katagen2 >= $script:MinKataImage" "$image" ($null -ne $imageVersion -and $imageVersion -ge $script:MinKataImage)
}

Export-ModuleMember -Function Test-AksRequirement
