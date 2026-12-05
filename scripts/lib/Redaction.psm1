$script:GuidPattern = '(?<![0-9a-f])[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?![0-9a-f])'
$script:JwtPattern = 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*'
$script:SecretKeyPattern = '(?<key>AccountKey|SharedAccessKey|SharedAccessSignature|sig)=(?!<)[^;&\s"'']+'
$script:UpnPattern = '[A-Za-z0-9._%+-]+@(?!users\.noreply\.github\.com\b)[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b'

function ConvertTo-RedactedText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][AllowEmptyString()][string]$Text,
        [hashtable]$Known = @{}
    )
    process {
        $r = $Text
        foreach ($k in $Known.Keys) {
            $r = [regex]::Replace($r, [regex]::Escape([string]$k), [string]$Known[$k], 'IgnoreCase')
        }
        $r = [regex]::Replace($r, $script:JwtPattern, '<token>')
        $r = [regex]::Replace($r, $script:SecretKeyPattern, '${key}=<redacted>', 'IgnoreCase')
        $r = [regex]::Replace($r, $script:GuidPattern, '<guid>', 'IgnoreCase')
        $r = [regex]::Replace($r, $script:UpnPattern, '<user-upn>', 'IgnoreCase')
        $r
    }
}

function Find-SensitiveText {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Path)
    $patterns = @($script:GuidPattern, $script:JwtPattern, $script:SecretKeyPattern, $script:UpnPattern)
    foreach ($file in (Get-ChildItem -Path $Path -File -ErrorAction Stop)) {
        $lineNo = 0
        foreach ($line in [System.IO.File]::ReadAllLines($file.FullName)) {
            $lineNo++
            foreach ($p in $patterns) {
                $m = [regex]::Match($line, $p, 'IgnoreCase')
                if ($m.Success) {
                    [pscustomobject]@{ Path = $file.FullName; Line = $lineNo; Match = $m.Value }
                    break
                }
            }
        }
    }
}

Export-ModuleMember -Function ConvertTo-RedactedText, Find-SensitiveText
