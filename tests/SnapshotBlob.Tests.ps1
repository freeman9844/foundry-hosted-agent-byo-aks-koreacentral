BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\scripts\lib\SnapshotBlob.psm1') -Force
}

Describe 'Select-BlobModifiedSince' {
    It 'compares lastModified in UTC regardless of local time zone' {
        $blobs = '[{"name":"old","properties":{"lastModified":"2026-12-05T08:50:00+00:00"}},
                   {"name":"new","properties":{"lastModified":"2026-12-05T08:55:00+00:00"}}]' | ConvertFrom-Json
        $since = [datetime]::new(2026, 12, 5, 8, 54, 0, [DateTimeKind]::Utc)
        (Select-BlobModifiedSince -Blobs $blobs -SinceUtc $since).name | Should -Be 'new'
    }
}
