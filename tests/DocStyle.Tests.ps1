BeforeDiscovery {
    $root = Split-Path $PSScriptRoot -Parent
    $script:moduleCases = Get-ChildItem (Join-Path $root 'docs') -Filter '0*.md' | Sort-Object Name | ForEach-Object {
        @{ Name = $_.Name; Path = $_.FullName; Number = $_.Name.Substring(0, 2) }
    }
    $script:markdownCases = @(@{ Name = 'README.md'; Path = (Join-Path $root 'README.md') }) + $script:moduleCases
}

BeforeAll {
    $script:root = Split-Path $PSScriptRoot -Parent
    $script:legendRows = '| 🟢 **실행** |', '| 👁️ **설명** |', '| 📋 **예상 출력** |', '| ⚠️ **주의** |'
    $script:markers = '👁️ **설명**', '🟢 **실행**', '📋 **예상 출력**', '⚠️ **주의**'

    function Get-ProseLines([string]$Text) {
        $inCode = $false
        foreach ($line in $Text -split "`r?`n") {
            if ($line -match '^\s*```') { $inCode = -not $inCode; continue }
            if (-not $inCode) { $line }
        }
    }

    function Get-GitHubSlug([string]$Heading) {
        $s = $Heading.Trim().ToLowerInvariant()
        $s = [regex]::Replace($s, '[^\p{L}\p{N}\p{M}\s_-]', '')
        $s -replace ' ', '-'
    }

    function Get-Anchors([string]$Path) {
        $seen = @{}
        foreach ($line in Get-ProseLines (Get-Content -Raw -Encoding utf8 $Path)) {
            if ($line -match '^#{1,6}\s+(.+?)\s*$') {
                $slug = Get-GitHubSlug $Matches[1]
                if ($seen.ContainsKey($slug)) { $seen[$slug]++; "$slug-$($seen[$slug])" }
                else { $seen[$slug] = 0; $slug }
            }
        }
    }

    function Get-StepSections([string]$Text) {
        $m = [regex]::Match($Text, '(?s)\n## 진행 순서\s*(.*?)\n## 트러블슈팅')
        if (-not $m.Success) { return @() }
        $body = $m.Groups[1].Value
        $heads = [regex]::Matches($body, '(?m)^(### \d+\) .+)$')
        for ($i = 0; $i -lt $heads.Count; $i++) {
            $start = $heads[$i].Index + $heads[$i].Length
            $end = if ($i + 1 -lt $heads.Count) { $heads[$i + 1].Index } else { $body.Length }
            [pscustomobject]@{ Heading = $heads[$i].Groups[1].Value.Trim(); Body = $body.Substring($start, $end - $start) }
        }
    }
}

Describe 'README workshop layout' {
    BeforeAll {
        $script:readme = Get-Content -Raw -Encoding utf8 (Join-Path $root 'README.md')
        $script:readmeLines = @($readme -split "`r?`n" | Where-Object { $_.Trim() })
    }

    It 'starts with a level-1 title followed by a blockquote summary' {
        $readmeLines[0] | Should -Match '^# .+'
        $readmeLines[1] | Should -Match '^> '
    }

    It 'has section <_>' -ForEach @('## 아키텍처', '## 검증 결과 요약', '## 학습 목표', '## 사전 요구사항', '## 모듈 목차', '## 시간표', '## 비용 개요',     '## 태그 범례', '## 참고 자료') {
        $readme | Should -Match "(?m)^$([regex]::Escape($_))\s*$"
    }

        It 'does not have the removed section <_>' -ForEach @('## 트러블슈팅 색인', '## 스크립트', '## 검증 환경') {
            $readme | Should -Not -Match "(?m)^$([regex]::Escape($_))\s*$"
        }

        It 'groups the references by topic and covers the related official docs' {
            $refs = [regex]::Match($readme, '(?s)\n## 참고 자료\s*\n(.*)$').Groups[1].Value
            ([regex]::Matches($refs, '(?m)^### ')).Count | Should -BeGreaterOrEqual 4
            foreach ($path in @('hosted-agent-own-aks-feature-availability', 'add-hosted-agent-guardrails', 'aks/use-pod-sandboxing', 'aks/workload-identity-overview', 'agent-framework/', 'foundry-hosted-agents-on-your-aks')) {
                $refs | Should -BeLike "*$path*"
            }
        }

    It 'places the intro deck section right after the architecture section' {
        $headings = @([regex]::Matches($readme, '(?m)^## (.+?)\s*$') | ForEach-Object { $_.Groups[1].Value })
        $headings.IndexOf('소개 장표') | Should -Be ($headings.IndexOf('아키텍처') + 1)
        $readme | Should -Match '\]\(slides/byoaks-intro\.pptx\)'
    }

    It 'places the verification summary right after the module list' {
        $headings = @([regex]::Matches($readme, '(?m)^## (.+?)\s*$') | ForEach-Object { $_.Groups[1].Value })
        $headings.IndexOf('검증 결과 요약') | Should -Be ($headings.IndexOf('모듈 목차') + 1)
    }

    It 'does not point to the removed new-shell restore sections' {
        $readme | Should -Not -Match '새 셸에서 상태 복구'
    }

    It 'states the verification window as 2026-12-05~10' {
        $readme | Should -BeLike '*이 가이드는 2026-12-05\~10 검증 기준입니다.*'
        $readme | Should -Not -Match '2026-12-05\\~08'
    }

    It 'does not list the removed V1~V4 extra verification results' {
        $readme | Should -Not -Match '추가-검증-결과|(?m)^\| V[1-4]\. '
    }

    It 'separates major sections with horizontal rules' {
        ([regex]::Matches($readme, '(?m)^---\s*$')).Count | Should -BeGreaterOrEqual 8
    }

    It 'presents prerequisites, modules and timetable as tables' {
        $readme | Should -Match '(?s)## 사전 요구사항.*?\n\|[^\n]+\|\r?\n\|(?:\s*-+\s*\|)+'
        $readme | Should -Match '(?s)## 모듈 목차.*?\n\|\s*#\s*\|\s*모듈\s*\|\s*한 줄 설명\s*\|'
        $readme | Should -Match '(?s)## 시간표.*?\n\|\s*모듈\s*\|\s*제목\s*\|\s*예상 시간\s*\|'
    }

    It 'contains the shared tag legend' {
        foreach ($row in $legendRows) { $readme | Should -BeLike "*$row*" }
    }
}

Describe 'Cleanup module scope' {
    BeforeAll {
        $script:cleanup = Get-Content -Raw -Encoding utf8 (Join-Path $root 'docs\07-troubleshooting-cleanup.md')
    }

    It 'covers only resource cleanup' {
        $cleanup | Should -Match '(?m)^# 07\. 리소스 정리\s*$'
        $cleanup | Should -Match '(?m)^### 1\) 리소스 그룹 삭제와 Foundry 계정 purge\s*$'
        $cleanup | Should -Not -Match '되짚기|추가 검증 결과|추가-검증-결과'
    }
}

Describe 'Module <Name> workshop layout' -ForEach $moduleCases {
    BeforeAll {
        $script:text = Get-Content -Raw -Encoding utf8 $Path
        $script:lines = @($text -split "`r?`n" | Where-Object { $_.Trim() })
        $script:steps = @(Get-StepSections $text)
    }

    It 'starts with a numbered title followed by a blockquote summary' {
        $lines[0] | Should -Match "^# $Number\. .+"
        $lines[1] | Should -Match '^> '
    }

    It 'has the module sections in order' {
        $order = '## 목표', '## 예상 소요 시간', '## 시작 전 상태', '## 태그 범례', '## 진행 순서', '## 트러블슈팅'
        $positions = foreach ($h in $order) { [regex]::Match($text, "(?m)^$([regex]::Escape($h))\s*$").Index }
        foreach ($h in $order) { $text | Should -Match "(?m)^$([regex]::Escape($h))\s*$" }
        $positions | Should -Be ($positions | Sort-Object)
    }

    It 'contains the shared tag legend' {
        foreach ($row in $legendRows) { $text | Should -BeLike "*$row*" }
    }

    It 'has numbered steps starting at 1)' {
        $steps.Count | Should -BeGreaterThan 0
        $steps.Heading | Where-Object { $_ -like '### 1)*' } | Should -Not -BeNullOrEmpty
    }

    It 'has no completion checkpoint section or references to it' {
        $text | Should -Not -Match '완료 체크포인트'
    }

    It 'has no optional new-shell restore section or references to it' {
        $text | Should -Not -Match '(?m)^## 0\. '
        $text | Should -Not -Match '새 셸에서 상태 복구|0\.(을|으로|의) '
    }

    It 'gives every step a standalone tag marker' {
        foreach ($step in $steps) {
            $prose = @(Get-ProseLines $step.Body)
            foreach ($line in $prose) {
                foreach ($marker in $markers) {
                    if ($line.Contains($marker)) { $line.Trim() | Should -Be $marker -Because "$($step.Heading) keeps '$marker' on its own line" }
                }
            }
            @($prose | Where-Object { $_.Trim() -in $markers }).Count | Should -BeGreaterThan 0 -Because "$($step.Heading) needs a marker"
        }
    }

    It 'introduces every PowerShell block with the run marker' {
        foreach ($step in $steps) {
            $previousEnd = 0
            $i = 0
            foreach ($block in [regex]::Matches($step.Body, '(?s)```powershell\r?\n.*?```')) {
                $i++
                $step.Body.Substring($previousEnd, $block.Index - $previousEnd) | Should -BeLike '*🟢 **실행***' -Because "$($step.Heading) block $i"
                $previousEnd = $block.Index + $block.Length
            }
        }
    }

    It 'ends with single-line previous/next navigation' {
        $text | Should -Match '이전 모듈: \[.+\]\(.+\) · 다음 모듈: \[.+\]\(.+\)'
    }
}

Describe 'Markdown hygiene in <Name>' -ForEach $markdownCases {
    BeforeAll {
        $script:text = Get-Content -Raw -Encoding utf8 $Path
        $script:prose = @(Get-ProseLines $text)
    }

    It 'escapes range tildes outside code' {
        $bad = $prose | Where-Object { ($_ -replace '`[^`]*`', '') -match '(?<!\\)~(?!~)' }
        $bad | Should -BeNullOrEmpty
    }

    It 'escapes pipes inside code spans in table rows' {
        $bad = $prose | Where-Object { $_ -match '^\|' } | Where-Object {
            foreach ($m in [regex]::Matches($_, '`[^`]*`')) { if ($m.Value -match '(?<!\\)\|') { $true; break } }
        }
        $bad | Should -BeNullOrEmpty
    }

    It 'has relative links that resolve to existing files and anchors' {
        $dir = Split-Path $Path -Parent
        $broken = foreach ($line in $prose) {
            foreach ($m in [regex]::Matches($line, '\]\(([^)\s]+)\)')) {
                $target = $m.Groups[1].Value
                if ($target -match '^(https?:|mailto:)') { continue }
                $file, $anchor = $target -split '#', 2
                $targetPath = if ($file) { Join-Path $dir $file } else { $Path }
                if (-not (Test-Path $targetPath)) { $target; continue }
                if ($anchor -and $targetPath -like '*.md' -and $anchor -notin @(Get-Anchors $targetPath)) { $target }
            }
        }
        $broken | Should -BeNullOrEmpty
    }
}
