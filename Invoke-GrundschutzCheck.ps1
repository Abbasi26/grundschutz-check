#Requires -Version 5.1
<#
.SYNOPSIS
    Runs GrundschutzCheck and writes HTML, Markdown, JSON, and CSV reports.
.DESCRIPTION
    Read-only. -Demo renders bundled fictional results and does not read the local system.
    Exit 0: every check passed (accepted risks count as passed for the exit code).
    Exit 1: at least one check failed. Exit 2: at least one check errored.
    With -BaselinePath and -FailOnRegression, exit 1 only when a check newly fails compared with the baseline.
    With -RequireSameHostBaseline, return exit 2 if the baseline host cannot be matched.
    With -FailOnSeverity, only failures at that catalog severity or above count for exit 1
    (order: critical, high, medium, low, informational). Combined with -FailOnRegression it filters
    the newly failing checks. Errors still exit 2. The reports are unchanged.
#>
[CmdletBinding()]
param(
    [switch]$Demo,
    [string]$CatalogPath,
    [string]$EvidencePath,
    [string]$OutputDirectory,
    [ValidateSet('All', 'Html', 'Markdown', 'Json', 'Csv')]
    [string[]]$Format = @('All'),
    [string]$Timestamp,
    [string]$ExceptionPath,
    [ValidateRange(0, [int]::MaxValue)]
    [int]$ExceptionExpiryWarningDays = 30,
    [string]$BaselinePath,
    [switch]$FailOnRegression,
    [switch]$RequireSameHostBaseline,
    [ValidateSet('critical', 'high', 'medium', 'low', 'informational')]
    [string]$FailOnSeverity,
    [ValidateSet('en', 'de')]
    [string]$Language = 'en',
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'GrundschutzCheck.psd1') -Force

$params = @{ Format = $Format; Language = $Language }
if ($Demo) { $params.Demo = $true }
if ($PSBoundParameters.ContainsKey('CatalogPath')) { $params.CatalogPath = $CatalogPath }
if ($PSBoundParameters.ContainsKey('EvidencePath')) { $params.EvidencePath = $EvidencePath }
if ($PSBoundParameters.ContainsKey('OutputDirectory')) { $params.OutputDirectory = $OutputDirectory }
if ($PSBoundParameters.ContainsKey('Timestamp')) { $params.Timestamp = $Timestamp }
if ($PSBoundParameters.ContainsKey('ExceptionPath')) { $params.ExceptionPath = $ExceptionPath }
if ($PSBoundParameters.ContainsKey('ExceptionExpiryWarningDays')) { $params.ExceptionExpiryWarningDays = $ExceptionExpiryWarningDays }
if ($PSBoundParameters.ContainsKey('BaselinePath')) { $params.BaselinePath = $BaselinePath }
if ([string]::IsNullOrWhiteSpace($BaselinePath)) {
    if ($FailOnRegression) { throw '-FailOnRegression needs -BaselinePath.' }
    if ($RequireSameHostBaseline) { throw '-RequireSameHostBaseline needs -BaselinePath.' }
}

$result = Invoke-GrundschutzCheck @params
$summary = $result.summary
$mode = [string]$result.evidence.mode
Write-Host ('GrundschutzCheck ' + $result.tool.version + ' (' + $mode + ')')
Write-Host ('pass=' + $summary.pass + ' fail=' + $summary.fail + ' error=' + $summary.error + ' not_applicable=' + $summary.not_applicable + ' accepted=' + $summary.accepted + ' total=' + $summary.total)
$comparison = $result.PSObject.Properties['comparison']
if ($null -ne $comparison) {
    $cmp = $comparison.Value
    Write-Host ('baseline: newly_failing=' + @($cmp.newly_failing).Count + ' fixed=' + @($cmp.fixed).Count + ' still_failing=' + @($cmp.still_failing).Count)
}
foreach ($name in @($result.outputs.PSObject.Properties.Name)) {
    Write-Host ($name + ': ' + $result.outputs.$name)
}

if ($PassThru) {
    $result
}

# Severity order from the catalog schema (src/Catalog.ps1); lower index = more severe.
$severityOrder = @('critical', 'high', 'medium', 'low', 'informational')
function Test-GsCountsForExit {
    param($Row)
    if (-not $FailOnSeverity) { return $true }
    $rank = [array]::IndexOf($severityOrder, ([string]$Row.severity).ToLowerInvariant())
    if ($rank -lt 0) { return $true }  # unknown severity: do not hide a failure
    return $rank -le [array]::IndexOf($severityOrder, $FailOnSeverity.ToLowerInvariant())
}

if ($summary.error -gt 0) { exit 2 }
if ($RequireSameHostBaseline -and ($null -eq $comparison -or $comparison.Value.same_host -ne $true)) {
    Write-Warning 'The baseline host fingerprint differs or is missing. This run cannot be compared safely for the exit gate.'
    exit 2
}
if ($FailOnRegression) {
    if (@(@($result.comparison.newly_failing) | Where-Object { $null -ne $_ -and (Test-GsCountsForExit $_) }).Count -gt 0) { exit 1 }
    exit 0
}
if ($FailOnSeverity) {
    if (@(@($result.results) | Where-Object { [string]$_.status -eq 'fail' -and (Test-GsCountsForExit $_) }).Count -gt 0) { exit 1 }
    exit 0
}
if ($summary.fail -gt 0) { exit 1 }
exit 0
