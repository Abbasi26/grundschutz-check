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
