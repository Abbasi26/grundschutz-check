BeforeAll {
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:RepoRoot 'GrundschutzCheck.psd1') -Force
    $script:Stamp = '2026-10-21T12:00:00Z'
}

Describe 'Paths relative to the PowerShell location' {
    BeforeEach {
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
        $script:Location = (New-Item -ItemType Directory -Path $folder).FullName
        Push-Location -LiteralPath $script:Location
    }

    AfterEach {
        Pop-Location
    }

    It 'writes every report format into a new relative output directory' {
        $report = Invoke-GrundschutzCheck -Demo -OutputDirectory (Join-Path '.' 'out') -Timestamp $script:Stamp

        foreach ($file in @('grundschutzcheck-report.html', 'grundschutzcheck-report.md', 'grundschutzcheck-report.json', 'grundschutzcheck-findings.csv')) {
            Test-Path -LiteralPath (Join-Path (Join-Path $script:Location 'out') $file) | Should -BeTrue
        }
        $report.outputs.json | Should -Be (Join-Path (Join-Path $script:Location 'out') 'grundschutzcheck-report.json')
        $report.summary.error | Should -Be 0
    }

    It 'reads exceptions from a relative path' {
        Copy-Item -LiteralPath (Join-Path (Join-Path $script:RepoRoot 'examples') 'exceptions.example.json') -Destination $script:Location

        $report = Invoke-GrundschutzCheck -Demo -OutputDirectory (Join-Path '.' 'out') -ExceptionPath (Join-Path '.' 'exceptions.example.json') -Timestamp $script:Stamp

        @($report.results | Where-Object { $_.id -eq 'GS-W11-004' })[0].status | Should -Be 'accepted'
        $report.summary.accepted | Should -Be 2
    }

    It 'reads a relative baseline from a previous demo report' {
        $baseline = Invoke-GrundschutzCheck -Demo -OutputDirectory (Join-Path '.' 'out') -Timestamp $script:Stamp
        $report = Invoke-GrundschutzCheck -Demo -OutputDirectory (Join-Path '.' 'compared') -BaselinePath (Join-Path (Join-Path '.' 'out') 'grundschutzcheck-report.json') -Timestamp $script:Stamp

        $report.comparison.baseline_generated_at | Should -Be $baseline.evidence.generated_at
        @($report.comparison.newly_failing).Count | Should -Be 0
        @($report.comparison.fixed).Count | Should -Be 0
        $report.comparison.same_host | Should -BeTrue
    }

    It 'reads a relative catalog and evidence file' {
        Copy-Item -LiteralPath (Join-Path (Join-Path $script:RepoRoot 'catalog') 'windows11-client.json') -Destination (Join-Path $script:Location 'catalog.json')
        Copy-Item -LiteralPath (Join-Path (Join-Path $script:RepoRoot 'demo') 'evidence.json') -Destination $script:Location

        $report = Invoke-GrundschutzCheck -Demo -CatalogPath (Join-Path '.' 'catalog.json') -EvidencePath (Join-Path '.' 'evidence.json') -OutputDirectory (Join-Path '.' 'out') -Timestamp $script:Stamp

        $report.summary.total | Should -Be 63
        $report.summary.error | Should -Be 0
    }

    It 'loads a relative path through Get-GsCatalog' {
        Copy-Item -LiteralPath (Join-Path (Join-Path $script:RepoRoot 'catalog') 'windows11-client.json') -Destination (Join-Path $script:Location 'catalog.json')

        $catalog = Get-GsCatalog -Path (Join-Path '.' 'catalog.json')

        $catalog.SourcePath | Should -Be (Join-Path $script:Location 'catalog.json')
        @($catalog.checks).Count | Should -Be 63
    }

    It 'imports a relative Grundschutz++ catalog path' {
        Copy-Item -LiteralPath (Join-Path (Join-Path $PSScriptRoot 'fixtures') 'grundschutzplusplus-mini.json') -Destination $script:Location

        $library = Import-GsGrundschutzPlusPlus -Path (Join-Path '.' 'grundschutzplusplus-mini.json')

        $library.source_path | Should -Be (Join-Path $script:Location 'grundschutzplusplus-mini.json')
        @($library.controls).Count | Should -Be 3
    }

    It 'resolves paths forwarded by the script wrapper in the current session' {
        Copy-Item -LiteralPath (Join-Path (Join-Path $script:RepoRoot 'examples') 'exceptions.example.json') -Destination $script:Location
        Invoke-GrundschutzCheck -Demo -OutputDirectory (Join-Path '.' 'out') -Timestamp $script:Stamp | Out-Null

        $report = & (Join-Path $script:RepoRoot 'Invoke-GrundschutzCheck.ps1') -Demo -OutputDirectory (Join-Path '.' 'wrapped') -ExceptionPath (Join-Path '.' 'exceptions.example.json') -BaselinePath (Join-Path (Join-Path '.' 'out') 'grundschutzcheck-report.json') -Timestamp $script:Stamp -PassThru

        $LASTEXITCODE | Should -Be 1
        $report.summary.accepted | Should -Be 2
        @($report.comparison.newly_failing).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path (Join-Path $script:Location 'wrapped') 'grundschutzcheck-report.html') | Should -BeTrue
    }
}
