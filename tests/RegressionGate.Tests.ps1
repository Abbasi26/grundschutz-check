BeforeAll {
    $script:entry = Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-GrundschutzCheck.ps1'
    $script:shell = (Get-Process -Id $PID).Path
    $script:stamp = '2026-10-21T12:00:00Z'
}

Describe 'GrundschutzCheck CLI regression gate' {
    It 'requires an exact known host match when requested and still writes the diagnostic report' {
        $baseDir = Join-Path $TestDrive 'base'
        & $script:shell -NoProfile -File $script:entry -Demo -Timestamp $script:stamp -Format Json -OutputDirectory $baseDir | Out-Null
        $LASTEXITCODE | Should -Be 1
        $baseline = Join-Path $baseDir 'grundschutzcheck-report.json'
        $out = Join-Path $TestDrive 'same'
        & $script:shell -NoProfile -File $script:entry -Demo -Timestamp $script:stamp -Format Json -OutputDirectory $out -BaselinePath $baseline -FailOnRegression -RequireSameHostBaseline | Out-Null
        $LASTEXITCODE | Should -Be 0

        $data = Get-Content -LiteralPath $baseline -Raw | ConvertFrom-Json
        $data.evidence.host_fingerprint_sha256 = 'f' * 64
        $data | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $baseline -Encoding UTF8
        $out = Join-Path $TestDrive 'different'
        & $script:shell -NoProfile -File $script:entry -Demo -Timestamp $script:stamp -Format Json -OutputDirectory $out -BaselinePath $baseline -FailOnRegression -RequireSameHostBaseline | Out-Null
        $LASTEXITCODE | Should -Be 2
        $report = Get-Content -LiteralPath (Join-Path $out 'grundschutzcheck-report.json') -Raw | ConvertFrom-Json
        $report.comparison.same_host | Should -BeFalse

        $data.evidence.host_fingerprint_sha256 = $null
        $data | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $baseline -Encoding UTF8
        $out = Join-Path $TestDrive 'unknown'
        & $script:shell -NoProfile -File $script:entry -Demo -Timestamp $script:stamp -Format Json -OutputDirectory $out -BaselinePath $baseline -FailOnRegression -RequireSameHostBaseline | Out-Null
        $LASTEXITCODE | Should -Be 2
    }

    It 'distinguishes an accepted exception from a verified fix without changing the gate' {
        $baseDir = Join-Path $TestDrive 'resolution-base'
        & $script:shell -NoProfile -File $script:entry -Demo -Timestamp $script:stamp -Format Json -OutputDirectory $baseDir | Out-Null
        $LASTEXITCODE | Should -Be 1
        $baseline = Join-Path $baseDir 'grundschutzcheck-report.json'
        $data = [System.IO.File]::ReadAllText($baseline) | ConvertFrom-Json
        ($data.results | Where-Object id -eq 'GS-W11-048').status = 'fail'
        $notApplicable = $data.results | Where-Object { $_.status -eq 'pass' } | Select-Object -First 1
        $notApplicable.status = 'fail'
        $catalogPath = Join-Path (Split-Path -Parent $script:entry) 'catalog/windows11-client.json'
        $catalog = [System.IO.File]::ReadAllText($catalogPath) | ConvertFrom-Json
        $catalogRow = $catalog.checks | Where-Object id -eq $notApplicable.id
        $catalogRow.evaluation = [pscustomobject]@{
            method = 'registry'; hive = 'HKLM'; path = 'SOFTWARE\SyntheticDemoOnly'; name = 'Missing'
            operator = 'equals'; expected = 1; when_absent = 'not_applicable'
        }
        $testCatalog = Join-Path $TestDrive 'resolution-catalog.json'
        [System.IO.File]::WriteAllText($testCatalog, ($catalog | ConvertTo-Json -Depth 30))
        [System.IO.File]::WriteAllText($baseline, ($data | ConvertTo-Json -Depth 30))
        $exceptions = Join-Path $TestDrive 'resolution-exceptions.json'
        [System.IO.File]::WriteAllText($exceptions, '{"exceptions":[{"check_id":"GS-W11-004","reason":"Demo exception","owner":"Example team","expires":"2026-10-28"}]}')

        $out = Join-Path $TestDrive 'resolution'
        & $script:shell -NoProfile -File $script:entry -Demo -Timestamp $script:stamp -Format All -CatalogPath $testCatalog -OutputDirectory $out -BaselinePath $baseline -ExceptionPath $exceptions -FailOnRegression | Out-Null
        $LASTEXITCODE | Should -Be 0
        $result = [System.IO.File]::ReadAllText((Join-Path $out 'grundschutzcheck-report.json')) | ConvertFrom-Json
        ($result.comparison.fixed.id -join ',') | Should -Be 'GS-W11-048'
        @($result.comparison.not_confirmed_fixed).Count | Should -Be 2
        $unverified = $result.comparison.not_confirmed_fixed | Where-Object id -eq 'GS-W11-004'
        $unverified.id | Should -Be 'GS-W11-004'
        $unverified.before | Should -Be 'fail'
        $unverified.after | Should -Be 'accepted'
        ($result.comparison.not_confirmed_fixed | Where-Object id -eq $notApplicable.id).after | Should -Be 'not_applicable'
        [System.IO.File]::ReadAllText((Join-Path $out 'grundschutzcheck-report.md')) | Should -Match 'Not confirmed fixed: GS-W11-004'
        [System.IO.File]::ReadAllText((Join-Path $out 'grundschutzcheck-report.html')) | Should -Match '(?s)<strong>Not confirmed fixed</strong>.*?GS-W11-004[^<]*accepted'
    }

    It 'counts failures with mixed-case severity input' {
        $out = Join-Path $TestDrive 'severity'
        & $script:shell -NoProfile -File $script:entry -Demo -Timestamp $script:stamp -Format Json -OutputDirectory $out -FailOnSeverity Informational | Out-Null
        $LASTEXITCODE | Should -Be 1
    }
}

Describe 'GrundschutzCheck CLI parameter compatibility' {
    It 'keeps the existing script parameter order before the new switch' {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:entry, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        ($ast.ParamBlock.Parameters.Name.VariablePath.UserPath -join ',') | Should -Be 'Demo,CatalogPath,EvidencePath,OutputDirectory,Format,Timestamp,ExceptionPath,ExceptionExpiryWarningDays,BaselinePath,FailOnRegression,FailOnSeverity,Language,PassThru,RequireSameHostBaseline'
    }
}
