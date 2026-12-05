$script:SandboxNodeLabel = 'agents.ai.azure.com/sandbox-node'
$script:KataNodeLabels = @(
    'kubernetes.azure.com/kata-mshv-vm-isolation',
    'kubernetes.azure.com/kata-vm-isolation'
)

function Get-LabelValue {
    param($Labels, [string]$Key)
    if ($null -eq $Labels) { return $null }
    $prop = $Labels.PSObject.Properties[$Key]
    if ($prop) { return [string]$prop.Value }
    return $null
}

function Get-SandboxPlacementReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject]$Pods,
        [Parameter(Mandatory)] [psobject]$Nodes,
        [string[]]$Namespace
    )

    $nodeLabels = @{}
    foreach ($n in @($Nodes.items)) { $nodeLabels[$n.metadata.name] = $n.metadata.labels }

    foreach ($p in @($Pods.items)) {
        $ns = $p.metadata.namespace
        if ($Namespace -and $ns -notin $Namespace) { continue }

        $nodeName = $p.spec.nodeName
        $labels = if ($nodeName) { $nodeLabels[$nodeName] }
        $runtime = [string]$p.spec.runtimeClassName
        $isSandbox = (Get-LabelValue $labels $script:SandboxNodeLabel) -eq 'true'
        $isKata = [bool]($script:KataNodeLabels | Where-Object { (Get-LabelValue $labels $_) -eq 'true' })

        [pscustomobject]@{
            Namespace     = $ns
            Pod           = $p.metadata.name
            Node          = $nodeName
            RuntimeClass  = $runtime
            NodeIsSandbox = $isSandbox
            NodeIsKata    = $isKata
            Pass          = $isSandbox -and $isKata -and ($runtime -match 'kata')
        }
    }
}

Export-ModuleMember -Function Get-SandboxPlacementReport
