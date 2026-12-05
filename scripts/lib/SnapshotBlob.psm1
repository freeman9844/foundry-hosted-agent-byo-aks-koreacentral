function Select-BlobModifiedSince {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Blobs,
        [Parameter(Mandatory)] [datetime]$SinceUtc
    )
    $Blobs | Where-Object { ([DateTimeOffset]$_.properties.lastModified).UtcDateTime -ge $SinceUtc.ToUniversalTime() }
}

Export-ModuleMember -Function Select-BlobModifiedSince
