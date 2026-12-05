BeforeAll {
    Import-Module "$PSScriptRoot/../scripts/lib/Redaction.psm1" -Force
}

Describe 'ConvertTo-RedactedText' {
    It 'replaces known subscription id' {
        ConvertTo-RedactedText -Text '/subscriptions/aaaaaaaa-0000-0000-0000-000000000001/rg' -Known @{ 'aaaaaaaa-0000-0000-0000-000000000001' = '<subscription-id>' } |
            Should -Be '/subscriptions/<subscription-id>/rg'
    }

    It 'redacts guid embedded in resource id and connection string' {
        ConvertTo-RedactedText -Text 'InstrumentationKey=11111111-2222-3333-4444-555555555555;IngestionEndpoint=https://x' |
            Should -Be 'InstrumentationKey=<guid>;IngestionEndpoint=https://x'
    }

    It 'redacts uppercase guid' {
        ConvertTo-RedactedText -Text 'id: AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE' | Should -Be 'id: <guid>'
    }

    It 'is idempotent' {
        $once = ConvertTo-RedactedText -Text 'x 11111111-2222-3333-4444-555555555555'
        ConvertTo-RedactedText -Text $once | Should -Be $once
    }

    It 'redacts bearer token and account key' {
        $r = ConvertTo-RedactedText -Text 'Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc AccountKey=Zm9vYmFy==;'
        $r | Should -Not -Match 'eyJ'
        $r | Should -Not -Match 'Zm9vYmFy'
    }

    It 'redacts upn' {
        ConvertTo-RedactedText -Text 'user: a.b@Contoso123.onmicrosoft.com' | Should -Be 'user: <user-upn>'
    }

    It 'redacts corporate email upn but keeps github noreply address' {
        ConvertTo-RedactedText -Text 'user: first.last@contoso.com' | Should -Be 'user: <user-upn>'
        ConvertTo-RedactedText -Text 'Copilot <1+Copilot@users.noreply.github.com>' | Should -Be 'Copilot <1+Copilot@users.noreply.github.com>'
    }

    It 'redacts guid glued to word characters' {
        ConvertTo-RedactedText -Text 'kv11111111-2222-3333-4444-555555555555 pe_11111111-2222-3333-4444-555555555555' |
            Should -Be 'kv<guid> pe_<guid>'
    }
}

Describe 'Find-SensitiveText' {
    It 'flags guid and account key but ignores placeholders' {
        $f = Join-Path $TestDrive 'd.md'
        Set-Content $f "ok <subscription-id>`nbad 11111111-2222-3333-4444-555555555555`nAccountKey=abc;"
        (Find-SensitiveText -Path $f).Line | Should -Be @(2, 3)
    }
}
