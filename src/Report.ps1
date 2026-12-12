Set-StrictMode -Version 1.0

function ConvertTo-GsHtmlText {
    param($Value)
    if ($null -eq $Value) { return '' }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function ConvertTo-GsMarkdownCell {
    param($Value)
    if ($null -eq $Value) { return '' }
    return (([string]$Value) -replace '\|', '\|' -replace "`r?`n", ' ')
}

function Get-GsPrimaryReference {
    param($Check)
    $refs = @(ConvertTo-GsArray (Get-GsProperty $Check 'references'))
    if ($refs.Count -eq 0) { return $null }
    return $refs[0]
}

function New-GsCountBag {
    return @{
        pass           = 0
        fail           = 0
        error          = 0
        not_applicable = 0
        accepted       = 0
        total          = 0
    }
}

function Add-GsCount {
    param($Bag, [string]$Status)
    $Bag.total += 1
    switch ($Status) {
        'pass' { $Bag.pass += 1 }
        'fail' { $Bag.fail += 1 }
        'error' { $Bag.error += 1 }
        'not_applicable' { $Bag.not_applicable += 1 }
        'accepted' { $Bag.accepted += 1 }
    }
}

function ConvertTo-GsCountObject {
    param($Bag, [string]$Id, [string]$Title)
    return [pscustomobject][ordered]@{
        id             = $Id
        title          = $Title
        pass           = $Bag.pass
        fail           = $Bag.fail
        error          = $Bag.error
        not_applicable = $Bag.not_applicable
        accepted       = $Bag.accepted
        total          = $Bag.total
    }
}

function New-GsReportDocument {
    param($Catalog, $Evidence, $Evaluations, [string]$Timestamp, [string]$Mode)
    $hostInfo = Get-GsProperty $Evidence 'host'
    $meta = Get-GsProperty $Catalog 'catalog'
    $moduleTitle = @{}
    foreach ($module in (ConvertTo-GsArray (Get-GsProperty $Catalog 'modules'))) {
        $moduleTitle[[string](Get-GsProperty $module 'id')] = [string](Get-GsProperty $module 'title')
    }
    $results = @()
    $moduleBags = @{}
    $moduleOrder = New-Object System.Collections.Generic.List[string]
    $practiceBags = @{}
    $practiceOrder = New-Object System.Collections.Generic.List[string]
    $summary = New-GsCountBag
    foreach ($pair in $Evaluations) {
        $check = $pair.Check
        $evaluation = $pair.Evaluation
        $module = Get-GsProperty $check 'module'
        $moduleId = [string](Get-GsProperty $module 'id')
        $primary = Get-GsPrimaryReference $check
        $refsOut = @()
        foreach ($ref in (ConvertTo-GsArray (Get-GsProperty $check 'references'))) {
            $framework = [string](Get-GsProperty $ref 'framework')
            $requirementId = Get-GsProperty $ref 'requirement_id'
            $refsOut += [pscustomobject][ordered]@{
                framework       = $framework
                requirement_id  = $requirementId
                title           = [string](Get-GsProperty $ref 'title')
                mapping         = [string](Get-GsProperty $ref 'mapping')
                source_id       = [string](Get-GsProperty $ref 'source_id')
                note            = [string](Get-GsProperty $ref 'note')
            }
            if ($framework -eq 'grundschutz-plus-plus' -and -not [string]::IsNullOrWhiteSpace([string]$requirementId)) {
                $practice = ([string]$requirementId).Split('.')[0]
                if (-not $practiceBags.ContainsKey($practice)) {
                    $practiceBags[$practice] = New-GsCountBag
                    $practiceOrder.Add($practice)
                }
                Add-GsCount -Bag $practiceBags[$practice] -Status $evaluation.Status
            }
        }
        if (-not $moduleBags.ContainsKey($moduleId)) {
            $moduleBags[$moduleId] = New-GsCountBag
            $moduleOrder.Add($moduleId)
        }
        Add-GsCount -Bag $moduleBags[$moduleId] -Status $evaluation.Status
        Add-GsCount -Bag $summary -Status $evaluation.Status
        $remediation = Get-GsProperty $check 'remediation'
        $results += [pscustomobject][ordered]@{
            id                    = [string](Get-GsProperty $check 'id')
            title                 = [string](Get-GsProperty $check 'title')
            status                = [string]$evaluation.Status
            severity              = [string](Get-GsProperty $check 'severity')
            mapping               = [string](Get-GsProperty $check 'mapping')
            windows11_carryover   = [string](Get-GsProperty $check 'windows11_carryover')
            module_id             = $moduleId
            module_title          = [string]$moduleTitle[$moduleId]
            requirement_id        = [string](Get-GsProperty $primary 'requirement_id')
            requirement_title     = [string](Get-GsProperty $primary 'title')
            references            = $refsOut
            expected              = [string]$evaluation.Expected
            actual                = [string]$evaluation.Actual
            message               = [string]$evaluation.Message
            rationale             = [string](Get-GsProperty $check 'rationale')
            conflict_note         = [string](Get-GsProperty $check 'conflict_note')
            applicability_note    = [string](Get-GsProperty $check 'applicability_note')
            exception             = (Get-GsProperty $evaluation 'Exception')
            remediation           = [pscustomobject][ordered]@{
                summary  = [string](Get-GsProperty $remediation 'summary')
                gpo      = [string](Get-GsProperty $remediation 'gpo')
                intune   = [string](Get-GsProperty $remediation 'intune')
                registry = [string](Get-GsProperty $remediation 'registry')
            }
        }
    }
    $modules = @()
    foreach ($id in $moduleOrder) {
        $title = ''
        if ($moduleTitle.ContainsKey($id)) { $title = [string]$moduleTitle[$id] }
        $modules += ConvertTo-GsCountObject -Bag $moduleBags[$id] -Id $id -Title $title
    }
    $practiceTitles = @{
        KONF = 'Konfiguration'
        BER  = 'Berechtigung'
        DET  = 'Detektion'
        ARCH = 'Architektur'
    }
    $practices = @()
    foreach ($id in $practiceOrder) {
        $title = $id
        if ($practiceTitles.ContainsKey($id)) { $title = [string]$practiceTitles[$id] }
        $practices += ConvertTo-GsCountObject -Bag $practiceBags[$id] -Id $id -Title $title
    }
    $notes = @()
    foreach ($note in (ConvertTo-GsArray (Get-GsProperty $Evidence 'notes'))) {
        $notes += [string]$note
    }
    if ($Mode -eq 'demo') {
        $notes = @('Demo mode used bundled fictional evidence. This report is not evidence about a real system.') + $notes
    }
    $audit = @()
    foreach ($row in (ConvertTo-GsArray (Get-GsProperty $Evidence 'auditpol'))) {
        $audit += [pscustomobject][ordered]@{
            subcategory = [string](Get-GsProperty $row 'subcategory')
            setting     = [string](Get-GsProperty $row 'setting')
        }
    }
    $limits = @()
    foreach ($limit in (ConvertTo-GsArray (Get-GsProperty $meta 'limits'))) {
        $limits += [pscustomobject][ordered]@{
            id    = [string](Get-GsProperty $limit 'id')
            title = [string](Get-GsProperty $limit 'title')
            note  = [string](Get-GsProperty $limit 'note')
        }
    }
    return [pscustomobject][ordered]@{
        tool     = [pscustomobject][ordered]@{
            name    = $script:GsToolName
            version = $script:GsToolVersion
        }
        catalog  = [pscustomobject][ordered]@{
            id             = [string](Get-GsProperty $meta 'id')
            title          = [string](Get-GsProperty $meta 'title')
            version        = [string](Get-GsProperty $meta 'version')
            schema_version = [string](Get-GsProperty $Catalog 'schema_version')
            limits         = $limits
        }
        evidence = [pscustomobject][ordered]@{
            generated_at             = $Timestamp
            mode                     = $Mode
            host_fingerprint_sha256  = (Get-GsHostFingerprint -HostInfo $hostInfo)
            host_fingerprint_note    = 'SHA-256 of the v1 canonical host string (name, domain, OS caption, version, build). The host name is not stored in this report.'
            platform                 = [pscustomobject][ordered]@{
                os_caption = [string](Get-GsProperty $hostInfo 'os_caption')
                os_version = [string](Get-GsProperty $hostInfo 'os_version')
                os_build   = [string](Get-GsProperty $hostInfo 'os_build')
            }
            audit_policy             = $audit
            notes                    = $notes
        }
        summary  = [pscustomobject][ordered]@{
            pass           = $summary.pass
            fail           = $summary.fail
            error          = $summary.error
            not_applicable = $summary.not_applicable
            accepted       = $summary.accepted
            total          = $summary.total
            modules        = $modules
            grundschutz_plus_plus = $practices
        }
        results  = $results
    }
}

function Get-GsHtmlStyle {
    return @'
:root { color-scheme: light; --ink:#142033; --muted:#5c6b7a; --line:#d5dde6; --paper:#f4f7fa; --card:#fff; --navy:#10243f; --fail:#9f1239; --pass:#166534; --err:#9a3412; --na:#3f6212; --chip:#e8eef5; }
* { box-sizing: border-box; }
body { margin:0; font:16px/1.45 "Segoe UI", "Liberation Sans", sans-serif; color:var(--ink); background:var(--paper); }
header { background:var(--navy); color:#fff; padding:28px 32px 22px; }
header h1 { margin:0 0 4px; font-size:28px; letter-spacing:-0.02em; }
header p { margin:0; color:#c9d6e5; }
main { padding:24px 32px 64px; max-width:1180px; margin:0 auto; }
.banner { border-left:4px solid #b45309; background:#fff7ed; padding:12px 14px; margin:0 0 16px; }
.banner.demo { border-color:#1d4ed8; background:#eff6ff; }
.grid { display:grid; grid-template-columns:repeat(4,1fr); gap:12px; margin:16px 0; }
.card { background:var(--card); border:1px solid var(--line); border-radius:8px; padding:14px 16px; }
.card .n { font-size:28px; font-weight:650; }
.card span { color:var(--muted); font-size:13px; }
.fail .n { color:var(--fail); } .pass .n { color:var(--pass); } .err .n { color:var(--err); }
table { width:100%; border-collapse:collapse; background:#fff; }
th, td { text-align:left; padding:8px 10px; border-bottom:1px solid var(--line); vertical-align:top; font-size:14px; }
th { font-size:12px; letter-spacing:.04em; text-transform:uppercase; color:var(--muted); }
.status { font-weight:650; text-transform:uppercase; font-size:12px; letter-spacing:.04em; }
.status.fail { color:var(--fail); } .status.pass { color:var(--pass); } .status.error { color:var(--err); } .status.not_applicable { color:var(--na); } .status.accepted { color:#7c3aed; }
.delta li { margin:2px 0; }
.sev { font-size:12px; }
.badge { display:inline-block; background:var(--chip); border-radius:99px; padding:1px 8px; font-size:12px; margin-right:4px; }
.badge.unverified { background:#ffedd5; color:#9a3412; }
.badge.verified { background:#dcfce7; color:#166534; }
details { margin-top:6px; }
pre { white-space:pre-wrap; font:13px/1.4 ui-monospace, Consolas, monospace; background:#f8fafc; padding:8px; border-radius:6px; }
.meta { display:grid; grid-template-columns:180px 1fr; gap:4px 12px; }
.meta div { padding:3px 0; border-bottom:1px solid var(--line); }
button { background:#fff; border:1px solid var(--line); border-radius:6px; padding:6px 10px; margin-right:6px; cursor:pointer; }
button.active { background:var(--navy); color:#fff; }
h2 { margin:28px 0 8px; font-size:20px; }
footer { color:var(--muted); font-size:13px; margin-top:28px; }
@media (max-width:800px) { .grid, .meta { grid-template-columns:1fr 1fr; } main, header { padding-left:16px; padding-right:16px; } }
@media print { button { display:none; } body { background:#fff; } }
'@
}

function Get-GsHtmlScript {
    return @'
function gscFilter(kind, button) {
  var rows = document.querySelectorAll("[data-status]");
  for (var i = 0; i < rows.length; i++) {
    var show = kind === "all" || rows[i].getAttribute("data-status") === kind;
    rows[i].style.display = show ? "" : "none";
  }
  var buttons = document.querySelectorAll("button[data-filter]");
  for (var j = 0; j < buttons.length; j++) {
    buttons[j].className = buttons[j] === button ? "active" : "";
  }
}
'@
}

function Get-GsHtmlLabels {
    param([string]$Language)
    if ($Language -eq 'de') {
        return @{
            Lang = 'de'; Title = 'GrundschutzCheck Prüfbericht'; Introduction = 'Nachweise zur Härtung von Windows-11-Clients nach BSI IT-Grundschutz und Grundschutz++.'
            Demo = 'Demo.'; DemoNotice = 'Diese Ergebnisse wurden aus mitgelieferten fiktiven Nachweisen erzeugt. Sie sind kein Audit eines echten Rechners.'
            ReadOnly = 'Nur-Lese-Lauf.'; ReadOnlyNotice = 'Remediation-Snippets sind Text. Dieser Lauf hat das System nicht verändert. Ein Pass ist ein Indikator, kein Nachweis, dass die gesamte BSI-Anforderung erfüllt ist.'
            Pass = 'Bestanden'; Fail = 'Fehlgeschlagen'; Error = 'Fehler'; Checks = 'Prüfungen'; Accepted = 'Akzeptiert'; NotApplicable = 'N/A'
            AcceptedRisks = 'akzeptierte Risiken.'; AcceptedNotice = 'Diese Prüfungen sind fehlgeschlagen, werden aber durch eine dokumentierte Ausnahme mit Verantwortlichem und Ablaufdatum abgedeckt. Sie werden mit dem Status ACCEPTED aufgeführt.'
            Changes = 'Änderungen seit der Baseline'; BaselineGenerated = 'Baseline erstellt am '; CatalogLower = ', Katalog '; DifferentHost = 'Die Baseline stammt von einem anderen Host.'
            NewlyFailing = 'Neu fehlgeschlagen'; Fixed = 'Behoben'; StillFailing = 'Weiterhin fehlgeschlagen'; NotConfirmedFixed = 'Nicht als behoben nachgewiesen'
            Evidence = 'Nachweise'; Generated = 'Erstellt (UTC)'; Mode = 'Modus'; Tool = 'Werkzeug'; Catalog = 'Katalog'; HostFingerprint = 'Host-Fingerprint'; FingerprintNote = 'Fingerprint-Hinweis'; Platform = 'Plattform'; Build = 'Build'
            PassLimits = 'Grenzen eines Pass'; SummaryByModule = 'Zusammenfassung nach BSI-Modul'; SummaryByPractice = 'Zusammenfassung nach Grundschutz++-Praxis'
            Module = 'Modul'; Practice = 'Praxis'; TitleCol = 'Titel'; PracticeNote = 'Die Zahlen enthalten jede Prüfung, die eine Anforderung dieser Praxis zitiert, einschließlich als ungeprüft markierter Zuordnungen.'
            All = 'Alle'; Status = 'Status'; Check = 'Prüfung'; Requirement = 'Anforderung'; Observed = 'Beobachtet'; Mapping = 'Zuordnung'; Carryover = 'Windows-11-Übernahme'
            Exception = 'Ausnahme'; Owner = 'Verantwortlicher: '; Expires = 'Gültig bis: '; Details = 'Begründung und Remediation (nicht angewendet)'; Registry = 'Registrierung'; NoId = '(keine ID)'; Expected = 'Erwartet: '; Actual = 'Ist: '
            AuditPolicy = 'Erfasste Audit-Richtlinie'; AuditNotice = 'Die vollständige erweiterte Audit-Richtlinie, die für diesen Lauf erfasst wurde. Oben werden nur Unterkategorien mit einer Katalogprüfung bewertet.'; Subcategory = 'Unterkategorie'; Setting = 'Einstellung'
            Footer = 'Keine Telemetrie. Die Daten blieben auf dem Rechner, der diese Datei erzeugt hat.'
        }
    }
    return @{
        Lang = 'en'; Title = 'GrundschutzCheck audit report'; Introduction = 'Windows 11 client hardening evidence against BSI IT-Grundschutz and Grundschutz++.'
        Demo = 'Demo.'; DemoNotice = 'These results were rendered from bundled fictional evidence. They are not an audit of a real computer.'
        ReadOnly = 'Read-only.'; ReadOnlyNotice = 'Remediation snippets are text. This run did not change the system. A pass is an indicator, not a certificate that the whole BSI requirement is met.'
        Pass = 'Pass'; Fail = 'Fail'; Error = 'Error'; Checks = 'Checks'; Accepted = 'Accepted'; NotApplicable = 'N/A'
        AcceptedRisks = 'accepted risk(s).'; AcceptedNotice = 'These checks fail, but a documented exception with an owner and an expiry date covers them. They are listed with status ACCEPTED.'
        Changes = 'Changes since baseline'; BaselineGenerated = 'Baseline generated '; CatalogLower = ', catalog '; DifferentHost = 'The baseline is from a different host.'
        NewlyFailing = 'Newly failing'; Fixed = 'Fixed'; StillFailing = 'Still failing'; NotConfirmedFixed = 'Not confirmed fixed'
        Evidence = 'Evidence'; Generated = 'Generated (UTC)'; Mode = 'Mode'; Tool = 'Tool'; Catalog = 'Catalog'; HostFingerprint = 'Host fingerprint'; FingerprintNote = 'Fingerprint note'; Platform = 'Platform'; Build = 'build'
        PassLimits = 'Limits of a pass'; SummaryByModule = 'Summary by BSI module'; SummaryByPractice = 'Summary by Grundschutz++ practice'
        Module = 'Module'; Practice = 'Practice'; TitleCol = 'Title'; PracticeNote = 'Counts include every check that cites a control in that practice, including citations marked unverified.'
        All = 'All'; Status = 'Status'; Check = 'Check'; Requirement = 'Requirement'; Observed = 'Observed'; Mapping = 'mapping'; Carryover = 'Windows 11 carry-over'
        Exception = 'Exception'; Owner = 'Owner: '; Expires = 'Expires: '; Details = 'Rationale and remediation (not applied)'; Registry = 'Registry'; NoId = '(no id)'; Expected = 'Expected: '; Actual = 'Actual: '
        AuditPolicy = 'Collected audit policy'; AuditNotice = 'The full advanced audit policy captured for this run. Only subcategories that have a catalog check are scored above.'; Subcategory = 'Subcategory'; Setting = 'Setting'
        Footer = 'No telemetry. Data stayed on the machine that produced this file.'
    }
}

function ConvertTo-GsHtmlReport {
    param($Document, [string]$Language = 'en')
    $e = $Document.evidence
    $s = $Document.summary
    $labels = Get-GsHtmlLabels -Language $Language
    $b = New-Object System.Text.StringBuilder
    [void]$b.AppendLine('<!DOCTYPE html>')
    [void]$b.AppendLine('<html lang="' + $labels.Lang + '"><head><meta charset="utf-8">')
    [void]$b.AppendLine('<meta name="viewport" content="width=device-width, initial-scale=1">')
    [void]$b.AppendLine('<title>' + $labels.Title + '</title>')
    [void]$b.AppendLine('<style>')
    [void]$b.AppendLine((Get-GsHtmlStyle))
    [void]$b.AppendLine('</style></head><body>')
    [void]$b.AppendLine('<header><h1>' + $labels.Title + '</h1>')
    [void]$b.AppendLine('<p>' + $labels.Introduction + '</p></header>')
    [void]$b.AppendLine('<main>')
    if ([string]$e.mode -eq 'demo') {
        [void]$b.AppendLine('<div class="banner demo"><strong>' + $labels.Demo + '</strong> ' + $labels.DemoNotice + '</div>')
    }
    [void]$b.AppendLine('<div class="banner"><strong>' + $labels.ReadOnly + '</strong> ' + $labels.ReadOnlyNotice + '</div>')
    [void]$b.AppendLine('<div class="grid">')
    [void]$b.AppendLine('<div class="card pass"><div class="n">' + $s.pass + '</div><span>' + $labels.Pass + '</span></div>')
    [void]$b.AppendLine('<div class="card fail"><div class="n">' + $s.fail + '</div><span>' + $labels.Fail + '</span></div>')
    [void]$b.AppendLine('<div class="card err"><div class="n">' + $s.error + '</div><span>' + $labels.Error + '</span></div>')
    [void]$b.AppendLine('<div class="card"><div class="n">' + $s.total + '</div><span>' + $labels.Checks + '</span></div>')
    [void]$b.AppendLine('</div>')
    if ([int]$s.accepted -gt 0) {
        [void]$b.AppendLine('<div class="banner"><strong>' + $s.accepted + ' ' + $labels.AcceptedRisks + '</strong> ' + $labels.AcceptedNotice + '</div>')
    }
    $cmp = Get-GsProperty $Document 'comparison'
    if ($null -ne $cmp) {
        [void]$b.AppendLine('<section class="card delta"><h2>' + $labels.Changes + '</h2>')
        [void]$b.AppendLine('<p>' + $labels.BaselineGenerated + (ConvertTo-GsHtmlText $cmp.baseline_generated_at) + $labels.CatalogLower + (ConvertTo-GsHtmlText $cmp.baseline_catalog_version) + '.' + $(if ($cmp.same_host -eq $false) { ' <strong>' + $labels.DifferentHost + '</strong>' } else { '' }) + '</p>')
        [void]$b.AppendLine('<p>' + $labels.NewlyFailing + ': ' + @($cmp.newly_failing).Count + ' &middot; ' + $labels.Fixed + ': ' + @($cmp.fixed).Count + ' &middot; ' + $labels.StillFailing + ': ' + @($cmp.still_failing).Count + '</p>')
        foreach ($group in @(@($labels.NewlyFailing, $cmp.newly_failing), @($labels.Fixed, $cmp.fixed), @($labels.NotConfirmedFixed, $cmp.not_confirmed_fixed))) {
            if (@($group[1]).Count -gt 0) {
                [void]$b.AppendLine('<p><strong>' + $group[0] + '</strong></p><ul>')
                foreach ($item in @($group[1])) {
                    [void]$b.AppendLine('<li>' + (ConvertTo-GsHtmlText $item.id) + ' ' + (ConvertTo-GsHtmlText $item.title) + ' (' + (ConvertTo-GsHtmlText $item.before) + ' &rarr; ' + (ConvertTo-GsHtmlText $item.after) + ')</li>')
                }
                [void]$b.AppendLine('</ul>')
            }
        }
        [void]$b.AppendLine('</section>')
    }
    [void]$b.AppendLine('<section class="card"><h2>' + $labels.Evidence + '</h2><div class="meta">')
    [void]$b.AppendLine('<div>' + $labels.Generated + '</div><div>' + (ConvertTo-GsHtmlText $e.generated_at) + '</div>')
    [void]$b.AppendLine('<div>' + $labels.Mode + '</div><div>' + (ConvertTo-GsHtmlText $e.mode) + '</div>')
    [void]$b.AppendLine('<div>' + $labels.Tool + '</div><div>' + (ConvertTo-GsHtmlText $Document.tool.name) + ' ' + (ConvertTo-GsHtmlText $Document.tool.version) + '</div>')
    [void]$b.AppendLine('<div>' + $labels.Catalog + '</div><div>' + (ConvertTo-GsHtmlText $Document.catalog.id) + ' ' + (ConvertTo-GsHtmlText $Document.catalog.version) + '</div>')
    [void]$b.AppendLine('<div>' + $labels.HostFingerprint + '</div><div><code>' + (ConvertTo-GsHtmlText $e.host_fingerprint_sha256) + '</code></div>')
    [void]$b.AppendLine('<div>' + $labels.FingerprintNote + '</div><div>' + (ConvertTo-GsHtmlText $e.host_fingerprint_note) + '</div>')
    [void]$b.AppendLine('<div>' + $labels.Platform + '</div><div>' + (ConvertTo-GsHtmlText $e.platform.os_caption) + ' / ' + (ConvertTo-GsHtmlText $e.platform.os_version) + ' / ' + $labels.Build + ' ' + (ConvertTo-GsHtmlText $e.platform.os_build) + '</div>')
    [void]$b.AppendLine('</div></section>')
    if (@($Document.catalog.limits).Count -gt 0) {
        [void]$b.AppendLine('<section class="card"><h2>' + $labels.PassLimits + '</h2><ul>')
        foreach ($limit in @($Document.catalog.limits)) {
            [void]$b.AppendLine('<li><strong>' + (ConvertTo-GsHtmlText $limit.title) + '.</strong> ' + (ConvertTo-GsHtmlText $limit.note) + '</li>')
        }
        [void]$b.AppendLine('</ul></section>')
    }
    [void]$b.AppendLine('<h2>' + $labels.SummaryByModule + '</h2>')
    [void]$b.AppendLine('<table><thead><tr><th>' + $labels.Module + '</th><th>' + $labels.TitleCol + '</th><th>' + $labels.Pass + '</th><th>' + $labels.Fail + '</th><th>' + $labels.Error + '</th><th>' + $labels.NotApplicable + '</th><th>' + $labels.Accepted + '</th></tr></thead><tbody>')
    foreach ($module in @($s.modules)) {
        [void]$b.AppendLine('<tr><td>' + (ConvertTo-GsHtmlText $module.id) + '</td><td>' + (ConvertTo-GsHtmlText $module.title) + '</td><td>' + $module.pass + '</td><td>' + $module.fail + '</td><td>' + $module.error + '</td><td>' + $module.not_applicable + '</td><td>' + $module.accepted + '</td></tr>')
    }
    [void]$b.AppendLine('</tbody></table>')
    [void]$b.AppendLine('<h2>' + $labels.SummaryByPractice + '</h2>')
    [void]$b.AppendLine('<p>' + $labels.PracticeNote + '</p>')
    [void]$b.AppendLine('<table><thead><tr><th>' + $labels.Practice + '</th><th>' + $labels.TitleCol + '</th><th>' + $labels.Pass + '</th><th>' + $labels.Fail + '</th><th>' + $labels.Error + '</th><th>' + $labels.NotApplicable + '</th><th>' + $labels.Accepted + '</th></tr></thead><tbody>')
    foreach ($practice in @($s.grundschutz_plus_plus)) {
        [void]$b.AppendLine('<tr><td>' + (ConvertTo-GsHtmlText $practice.id) + '</td><td>' + (ConvertTo-GsHtmlText $practice.title) + '</td><td>' + $practice.pass + '</td><td>' + $practice.fail + '</td><td>' + $practice.error + '</td><td>' + $practice.not_applicable + '</td><td>' + $practice.accepted + '</td></tr>')
    }
    [void]$b.AppendLine('</tbody></table>')
    [void]$b.AppendLine('<h2>' + $labels.Checks + '</h2>')
    [void]$b.AppendLine('<p><button type="button" data-filter="all" class="active" onclick="gscFilter(''all'', this)">' + $labels.All + '</button>')
    [void]$b.AppendLine('<button type="button" data-filter="fail" onclick="gscFilter(''fail'', this)">' + $labels.Fail + '</button>')
    [void]$b.AppendLine('<button type="button" data-filter="error" onclick="gscFilter(''error'', this)">' + $labels.Error + '</button>')
    [void]$b.AppendLine('<button type="button" data-filter="accepted" onclick="gscFilter(''accepted'', this)">' + $labels.Accepted + '</button>')
    [void]$b.AppendLine('<button type="button" data-filter="pass" onclick="gscFilter(''pass'', this)">' + $labels.Pass + '</button></p>')
    [void]$b.AppendLine('<table><thead><tr><th>' + $labels.Status + '</th><th>' + $labels.Check + '</th><th>' + $labels.Requirement + '</th><th>' + $labels.Observed + '</th></tr></thead><tbody>')
    foreach ($row in @($Document.results)) {
        [void]$b.AppendLine('<tr data-status="' + (ConvertTo-GsHtmlText $row.status) + '"><td><div class="status ' + (ConvertTo-GsHtmlText $row.status) + '">' + (ConvertTo-GsHtmlText $row.status) + '</div><div class="sev">' + (ConvertTo-GsHtmlText $row.severity) + '</div></td><td>')
        [void]$b.AppendLine('<strong>' + (ConvertTo-GsHtmlText $row.id) + '</strong> ' + (ConvertTo-GsHtmlText $row.title))
        [void]$b.AppendLine('<div><span class="badge ' + (ConvertTo-GsHtmlText $row.mapping) + '">' + $labels.Mapping + ' ' + (ConvertTo-GsHtmlText $row.mapping) + '</span>')
        [void]$b.AppendLine('<span class="badge ' + (ConvertTo-GsHtmlText $row.windows11_carryover) + '">' + $labels.Carryover + ' ' + (ConvertTo-GsHtmlText $row.windows11_carryover) + '</span></div>')
        if (-not [string]::IsNullOrWhiteSpace([string]$row.conflict_note)) {
            [void]$b.AppendLine('<div class="banner">' + (ConvertTo-GsHtmlText $row.conflict_note) + '</div>')
        }
        $ex = Get-GsProperty $row 'exception'
        if ($null -ne $ex) {
            [void]$b.AppendLine('<div class="banner">' + $labels.Exception + ' (' + (ConvertTo-GsHtmlText $ex.state) + '): ' + (ConvertTo-GsHtmlText $ex.reason) + ' ' + $labels.Owner + (ConvertTo-GsHtmlText $ex.owner) + '. ' + $labels.Expires + (ConvertTo-GsHtmlText $ex.expires) + '.</div>')
        }
        [void]$b.AppendLine('<details><summary>' + $labels.Details + '</summary>')
        [void]$b.AppendLine('<p>' + (ConvertTo-GsHtmlText $row.rationale) + '</p>')
        if (-not [string]::IsNullOrWhiteSpace([string]$row.applicability_note)) {
            [void]$b.AppendLine('<p>' + (ConvertTo-GsHtmlText $row.applicability_note) + '</p>')
        }
        [void]$b.AppendLine('<p><strong>GPO.</strong></p><pre>' + (ConvertTo-GsHtmlText $row.remediation.gpo) + '</pre>')
        [void]$b.AppendLine('<p><strong>Intune.</strong></p><pre>' + (ConvertTo-GsHtmlText $row.remediation.intune) + '</pre>')
        [void]$b.AppendLine('<p><strong>' + $labels.Registry + '.</strong></p><pre>' + (ConvertTo-GsHtmlText $row.remediation.registry) + '</pre>')
        [void]$b.AppendLine('<p>' + (ConvertTo-GsHtmlText $row.remediation.summary) + '</p></details></td><td>')
        [void]$b.AppendLine('<div>' + (ConvertTo-GsHtmlText $row.requirement_id) + '</div><div>' + (ConvertTo-GsHtmlText $row.requirement_title) + '</div>')
        foreach ($ref in @($row.references)) {
            $rid = [string]$ref.requirement_id
            if ([string]::IsNullOrWhiteSpace($rid)) { $rid = $labels.NoId }
            [void]$b.AppendLine('<div><span class="badge ' + (ConvertTo-GsHtmlText $ref.mapping) + '">' + (ConvertTo-GsHtmlText $ref.mapping) + '</span> ' + (ConvertTo-GsHtmlText $ref.framework) + ' ' + (ConvertTo-GsHtmlText $rid) + '</div>')
        }
        [void]$b.AppendLine('</td><td><div>' + $labels.Expected + (ConvertTo-GsHtmlText $row.expected) + '</div><div>' + $labels.Actual + (ConvertTo-GsHtmlText $row.actual) + '</div><div>' + (ConvertTo-GsHtmlText $row.message) + '</div></td></tr>')
    }
    [void]$b.AppendLine('</tbody></table>')
    [void]$b.AppendLine('<h2>' + $labels.AuditPolicy + '</h2>')
    [void]$b.AppendLine('<p>' + $labels.AuditNotice + '</p>')
    [void]$b.AppendLine('<table><thead><tr><th>' + $labels.Subcategory + '</th><th>' + $labels.Setting + '</th></tr></thead><tbody>')
    foreach ($row in @($e.audit_policy)) {
        [void]$b.AppendLine('<tr><td>' + (ConvertTo-GsHtmlText $row.subcategory) + '</td><td>' + (ConvertTo-GsHtmlText $row.setting) + '</td></tr>')
    }
    [void]$b.AppendLine('</tbody></table>')
    [void]$b.AppendLine('<footer><p>' + $labels.Footer + '</p>')
    foreach ($note in @($e.notes)) {
        [void]$b.AppendLine('<p>' + (ConvertTo-GsHtmlText $note) + '</p>')
    }
    [void]$b.AppendLine('</footer></main><script>')
    [void]$b.AppendLine((Get-GsHtmlScript))
    [void]$b.AppendLine('</script></body></html>')
    return $b.ToString()
}

function Get-GsMarkdownLabels {
    param([string]$Language)
    if ($Language -eq 'de') {
        return @{
            Title                = '# GrundschutzCheck Prüfbericht'
            DemoNotice           = '> Demo. Diese Ergebnisse wurden aus mitgelieferten fiktiven Nachweisen erzeugt. Sie sind kein Audit eines echten Rechners.'
            ReadOnly             = 'Nur-Lese-Lauf. Remediation-Snippets wurden nicht angewendet.'
            Evidence             = '## Nachweise'
            Generated            = '- Erstellt (UTC): '
            ModeLabel            = '- Modus: '
            Tool                 = '- Werkzeug: '
            Catalog              = '- Katalog: '
            HostFingerprint      = '- Host-Fingerprint (SHA-256): '
            Platform             = '- Plattform: '
            Summary              = '## Zusammenfassung'
            NotApplicable        = '- Nicht anwendbar: '
            AcceptedRisk         = '- Akzeptiertes Risiko (dokumentierte Ausnahme): '
            Total                = '- Gesamt: '
            ChangesSinceBaseline = '## Änderungen seit der Baseline'
            BaselineGenerated    = 'Baseline erstellt am '
            CatalogSuffix        = ', Katalog '
            DifferentHost        = '> Die Baseline stammt von einem anderen Host.'
            Change               = 'Änderung'
            Count                = 'Anzahl'
            NewlyFailingRow      = 'Neu fehlgeschlagen'
            FixedRow             = 'Behoben'
            NotConfirmedFixedRow = 'Nicht als behoben nachgewiesen'
            NotConfirmedFixedItem = '- Nicht als behoben nachgewiesen: '
            StillFailingRow      = 'Weiterhin fehlgeschlagen'
            NewChecksRow         = 'Neue Prüfungen'
            RemovedChecksRow     = 'Entfernte Prüfungen'
            NewlyFailingItem     = '- Neu fehlgeschlagen: '
            FixedItem            = '- Behoben: '
            SummaryByModule      = '## Zusammenfassung nach BSI-Modul'
            Module               = 'Modul'
            Practice             = 'Praxis'
            TitleCol             = 'Titel'
            SummaryByPractice    = '## Zusammenfassung nach Grundschutz++-Praxis'
            Checks               = '## Prüfungen'
            Requirement          = '- Anforderung: '
            ModuleDetail         = '- Modul: '
            Mapping              = '- Zuordnung: '
            Windows11Carryover   = '- Windows-11-Übernahme: '
            Expected             = '- Erwartet: '
            Actual               = '- Ist: '
            ExceptionPrefix      = '- Ausnahme ('
            ExceptionSuffix      = '): '
            Owner                = 'Verantwortlicher: '
            Expires              = 'Gültig bis: '
            Conflict             = 'Konflikt: '
            AuditPolicy          = '## Erfasste Audit-Richtlinie'
            Subcategory          = 'Unterkategorie'
            Setting              = 'Einstellung'
            Footer               = 'Keine Telemetrie. Die Daten blieben auf dem Rechner, der diese Datei erzeugt hat.'
        }
    }
    return @{
        Title                = '# GrundschutzCheck audit report'
        DemoNotice           = '> Demo. These results were rendered from bundled fictional evidence. They are not an audit of a real computer.'
        ReadOnly             = 'Read-only run. Remediation snippets were not applied.'
        Evidence             = '## Evidence'
        Generated            = '- Generated (UTC): '
        ModeLabel            = '- Mode: '
        Tool                 = '- Tool: '
        Catalog              = '- Catalog: '
        HostFingerprint      = '- Host fingerprint (SHA-256): '
        Platform             = '- Platform: '
        Summary              = '## Summary'
        NotApplicable        = '- Not applicable: '
        AcceptedRisk         = '- Accepted risk (documented exception): '
        Total                = '- Total: '
        ChangesSinceBaseline = '## Changes since baseline'
        BaselineGenerated    = 'Baseline generated '
        CatalogSuffix        = ', catalog '
        DifferentHost        = '> The baseline is from a different host.'
        Change               = 'Change'
        Count                = 'Count'
        NewlyFailingRow      = 'Newly failing'
        FixedRow             = 'Fixed'
        NotConfirmedFixedRow = 'Not confirmed fixed'
        NotConfirmedFixedItem = '- Not confirmed fixed: '
        StillFailingRow      = 'Still failing'
        NewChecksRow         = 'New checks'
        RemovedChecksRow     = 'Removed checks'
        NewlyFailingItem     = '- Newly failing: '
        FixedItem            = '- Fixed: '
        SummaryByModule      = '## Summary by BSI module'
        Module               = 'Module'
        Practice             = 'Practice'
        TitleCol             = 'Title'
        SummaryByPractice    = '## Summary by Grundschutz++ practice'
        Checks               = '## Checks'
        Requirement          = '- Requirement: '
        ModuleDetail         = '- Module: '
        Mapping              = '- Mapping: '
        Windows11Carryover   = '- Windows 11 carry-over: '
        Expected             = '- Expected: '
        Actual               = '- Actual: '
        ExceptionPrefix      = '- Exception ('
        ExceptionSuffix      = '): '
        Owner                = 'Owner: '
        Expires              = 'Expires: '
        Conflict             = 'Conflict: '
        AuditPolicy          = '## Collected audit policy'
        Subcategory          = 'Subcategory'
        Setting              = 'Setting'
        Footer               = 'No telemetry. Data stayed on the machine that produced this file.'
    }
}

function ConvertTo-GsMarkdownReport {
    param($Document, [string]$Language = 'en')
    $e = $Document.evidence
    $s = $Document.summary
    $labels = Get-GsMarkdownLabels -Language $Language
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($labels.Title)
    $lines.Add('')
    if ([string]$e.mode -eq 'demo') {
        $lines.Add($labels.DemoNotice)
        $lines.Add('')
    }
    $lines.Add($labels.ReadOnly)
    $lines.Add('')
    $lines.Add($labels.Evidence)
    $lines.Add('')
    $lines.Add($labels.Generated + $e.generated_at)
    $lines.Add($labels.ModeLabel + $e.mode)
    $lines.Add($labels.Tool + $Document.tool.name + ' ' + $Document.tool.version)
    $lines.Add($labels.Catalog + $Document.catalog.id + ' ' + $Document.catalog.version)
    $lines.Add($labels.HostFingerprint + '`' + $e.host_fingerprint_sha256 + '`')
    $lines.Add('- ' + $e.host_fingerprint_note)
    $lines.Add($labels.Platform + $e.platform.os_caption + ' / ' + $e.platform.os_version + ' / build ' + $e.platform.os_build)
    foreach ($note in (ConvertTo-GsArray $e.notes)) {
        if ([string]$e.mode -eq 'demo' -and $note -eq 'Demo mode used bundled fictional evidence. This report is not evidence about a real system.') {
            continue
        }
        $lines.Add('- ' + (ConvertTo-GsMarkdownCell $note))
    }
    $lines.Add('')
    $lines.Add($labels.Summary)
    $lines.Add('')
    $lines.Add('- Pass: ' + $s.pass)
    $lines.Add('- Fail: ' + $s.fail)
    $lines.Add('- Error: ' + $s.error)
    $lines.Add($labels.NotApplicable + $s.not_applicable)
    if ([int]$s.accepted -gt 0) {
        $lines.Add($labels.AcceptedRisk + $s.accepted)
    }
    $lines.Add($labels.Total + $s.total)
    $lines.Add('')
    if (@($Document.catalog.limits).Count -gt 0) {
        $lines.Add('## Grenzen eines Pass')
        $lines.Add('')
        foreach ($limit in @($Document.catalog.limits)) {
            $lines.Add('- **' + (ConvertTo-GsMarkdownCell $limit.title) + '.** ' + (ConvertTo-GsMarkdownCell $limit.note))
        }
        $lines.Add('')
    }
    $cmp = Get-GsProperty $Document 'comparison'
    if ($null -ne $cmp) {
        $lines.Add($labels.ChangesSinceBaseline)
        $lines.Add('')
        $lines.Add($labels.BaselineGenerated + $cmp.baseline_generated_at + $labels.CatalogSuffix + $cmp.baseline_catalog_version + '.')
        if ($cmp.same_host -eq $false) {
            $lines.Add('')
            $lines.Add($labels.DifferentHost)
        }
        $lines.Add('')
        $lines.Add('| ' + $labels.Change + ' | ' + $labels.Count + ' |')
        $lines.Add('| --- | --- |')
        $lines.Add('| ' + $labels.NewlyFailingRow + ' | ' + @($cmp.newly_failing).Count + ' |')
        $lines.Add('| ' + $labels.FixedRow + ' | ' + @($cmp.fixed).Count + ' |')
        $lines.Add('| ' + $labels.NotConfirmedFixedRow + ' | ' + @($cmp.not_confirmed_fixed).Count + ' |')
        $lines.Add('| ' + $labels.StillFailingRow + ' | ' + @($cmp.still_failing).Count + ' |')
        $lines.Add('| ' + $labels.NewChecksRow + ' | ' + @($cmp.new_checks).Count + ' |')
        $lines.Add('| ' + $labels.RemovedChecksRow + ' | ' + @($cmp.removed_checks).Count + ' |')
        $lines.Add('')
        foreach ($item in @($cmp.newly_failing)) {
            $lines.Add($labels.NewlyFailingItem + $item.id + ' ' + (ConvertTo-GsMarkdownCell $item.title) + ' (' + $item.before + ' -> ' + $item.after + ')')
        }
        foreach ($item in @($cmp.fixed)) {
            $lines.Add($labels.FixedItem + $item.id + ' ' + (ConvertTo-GsMarkdownCell $item.title) + ' (' + $item.before + ' -> ' + $item.after + ')')
        }
        foreach ($item in @($cmp.not_confirmed_fixed)) {
            $lines.Add($labels.NotConfirmedFixedItem + $item.id + ' ' + (ConvertTo-GsMarkdownCell $item.title) + ' (' + $item.before + ' -> ' + $item.after + ')')
        }
        $lines.Add('')
    }
    $lines.Add($labels.SummaryByModule)
    $lines.Add('')
    $lines.Add('| ' + $labels.Module + ' | ' + $labels.TitleCol + ' | Pass | Fail | Error | N/A | Accepted |')
    $lines.Add('| --- | --- | --- | --- | --- | --- | --- |')
    foreach ($module in @($s.modules)) {
        $lines.Add('| ' + (ConvertTo-GsMarkdownCell $module.id) + ' | ' + (ConvertTo-GsMarkdownCell $module.title) + ' | ' + $module.pass + ' | ' + $module.fail + ' | ' + $module.error + ' | ' + $module.not_applicable + ' | ' + $module.accepted + ' |')
    }
    $lines.Add('')
    $lines.Add($labels.SummaryByPractice)
    $lines.Add('')
    $lines.Add('| ' + $labels.Practice + ' | ' + $labels.TitleCol + ' | Pass | Fail | Error | N/A | Accepted |')
    $lines.Add('| --- | --- | --- | --- | --- | --- | --- |')
    foreach ($practice in @($s.grundschutz_plus_plus)) {
        $lines.Add('| ' + (ConvertTo-GsMarkdownCell $practice.id) + ' | ' + (ConvertTo-GsMarkdownCell $practice.title) + ' | ' + $practice.pass + ' | ' + $practice.fail + ' | ' + $practice.error + ' | ' + $practice.not_applicable + ' | ' + $practice.accepted + ' |')
    }
    $lines.Add('')
    $lines.Add($labels.Checks)
    $lines.Add('')
    foreach ($row in @($Document.results)) {
        $lines.Add('### ' + $row.id + ' - ' + $row.status + ' (' + $row.severity + ')')
        $lines.Add('')
        $lines.Add($row.title)
        $lines.Add('')
        $lines.Add($labels.Requirement + $row.requirement_id + ' ' + $row.requirement_title)
        $lines.Add($labels.ModuleDetail + $row.module_id)
        $lines.Add($labels.Mapping + $row.mapping)
        $lines.Add($labels.Windows11Carryover + $row.windows11_carryover)
        $lines.Add($labels.Expected + $row.expected)
        $lines.Add($labels.Actual + $row.actual)
        $lines.Add('- ' + $row.message)
        $ex = Get-GsProperty $row 'exception'
        if ($null -ne $ex) {
            $lines.Add($labels.ExceptionPrefix + $ex.state + $labels.ExceptionSuffix + $ex.reason + ' ' + $labels.Owner + $ex.owner + '. ' + $labels.Expires + $ex.expires + '.')
        }
        if (-not [string]::IsNullOrWhiteSpace([string]$row.conflict_note)) {
            $lines.Add('')
            $lines.Add($labels.Conflict + ' ' + $row.conflict_note)
        }
        $lines.Add('')
        $lines.Add($row.rationale)
        $lines.Add('')
        $lines.Add('GPO:')
        $lines.Add('')
        $lines.Add('```')
        $lines.Add([string]$row.remediation.gpo)
        $lines.Add('```')
        $lines.Add('')
        $lines.Add('Intune:')
        $lines.Add('')
        $lines.Add('```')
        $lines.Add([string]$row.remediation.intune)
        $lines.Add('```')
        $lines.Add('')
        $lines.Add('Registry:')
        $lines.Add('')
        $lines.Add('```')
        $lines.Add([string]$row.remediation.registry)
        $lines.Add('```')
        $lines.Add('')
    }
    $lines.Add($labels.AuditPolicy)
    $lines.Add('')
    $lines.Add('| ' + $labels.Subcategory + ' | ' + $labels.Setting + ' |')
    $lines.Add('| --- | --- |')
    foreach ($row in @($e.audit_policy)) {
        $lines.Add('| ' + (ConvertTo-GsMarkdownCell $row.subcategory) + ' | ' + (ConvertTo-GsMarkdownCell $row.setting) + ' |')
    }
    $lines.Add('')
    $lines.Add($labels.Footer)
    $lines.Add('')
    return ($lines -join "`n")
}

function ConvertTo-GsCsvReport {
    param($Document)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('id,title,status,severity,mapping,windows11_carryover,module_id,requirement_id,expected,actual,message')
    foreach ($row in @($Document.results)) {
        $fields = @(
            $row.id, $row.title, $row.status, $row.severity, $row.mapping, $row.windows11_carryover,
            $row.module_id, $row.requirement_id, $row.expected, $row.actual, $row.message
        )
        $encoded = @()
        foreach ($field in $fields) {
            $text = [string]$field
            if ($text -match '^\s*[=+@-]') {
                $text = "'" + $text
            }
            $text = $text -replace '"', '""'
            $encoded += ('"' + $text + '"')
        }
        $lines.Add($encoded -join ',')
    }
    return ($lines -join "`n")
}

function Write-GsUtf8 {
    param([string]$Path, [string]$Text)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    # Stage beside the destination so a failed write cannot truncate it.
    $target = [System.IO.Path]::GetFullPath($Path)
    $temp = [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($target), [System.IO.Path]::GetRandomFileName())
    try {
        [System.IO.File]::WriteAllText($temp, $Text, $utf8)
        if ([System.IO.File]::Exists($target)) {
            [System.IO.File]::Replace($temp, $target, [System.Management.Automation.Language.NullString]::Value)
        } else {
            [System.IO.File]::Move($temp, $target)
        }
    } finally {
        if ([System.IO.File]::Exists($temp)) { [System.IO.File]::Delete($temp) }
    }
}

function Write-GsReportFiles {
    param($Document, [string]$Directory, [string[]]$Formats, [string]$Language = 'en')
    if (-not (Test-Path -LiteralPath $Directory)) {
        New-Item -ItemType Directory -Path $Directory | Out-Null
    }
    $selected = @()
    foreach ($format in $Formats) {
        if ($format -eq 'All') {
            $selected += @('Html', 'Markdown', 'Json', 'Csv')
        }
        else {
            $selected += $format
        }
    }
    $written = [ordered]@{}
    if ($selected -contains 'Html') {
        $path = Join-Path $Directory 'grundschutzcheck-report.html'
        Write-GsUtf8 -Path $path -Text (ConvertTo-GsHtmlReport -Document $Document -Language $Language)
        $written.html = $path
    }
    if ($selected -contains 'Markdown') {
        $path = Join-Path $Directory 'grundschutzcheck-report.md'
        Write-GsUtf8 -Path $path -Text (ConvertTo-GsMarkdownReport -Document $Document -Language $Language)
        $written.markdown = $path
    }
    if ($selected -contains 'Json') {
        $path = Join-Path $Directory 'grundschutzcheck-report.json'
        $json = $Document | ConvertTo-Json -Depth 12
        Write-GsUtf8 -Path $path -Text $json
        $written.json = $path
    }
    if ($selected -contains 'Csv') {
        $path = Join-Path $Directory 'grundschutzcheck-findings.csv'
        Write-GsUtf8 -Path $path -Text (ConvertTo-GsCsvReport -Document $Document)
        $written.csv = $path
    }
    return [pscustomobject]$written
}
