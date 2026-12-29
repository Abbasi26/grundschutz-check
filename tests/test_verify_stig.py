"""Offline tests for tools/verify_stig.py with an ids-only XCCDF fixture."""

import json
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
TOOL = ROOT / "tools" / "verify_stig.py"
FIXTURE = ROOT / "tests" / "fixtures" / "stig-windows11-subset-xccdf.xml"


def run(path: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, str(TOOL), str(path), *args], check=False, capture_output=True, text=True, cwd=ROOT)


@pytest.fixture(scope="module")
def scratch_dir():
    parent = ROOT / ".tmp"
    parent.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix="test-verify-stig-", dir=parent))
    try:
        yield folder
    finally:
        shutil.rmtree(folder, ignore_errors=True)


def scratch(folder: Path, name: str, text: str) -> Path:
    path = folder / name
    path.write_text(text, encoding="utf-8")
    return path


def test_fixture_matches_catalog_ids():
    result = run(FIXTURE)
    assert result.returncode == 0, result.stderr
    assert "match V2R11" in result.stdout


def test_changed_rule_revision_is_reported(scratch_dir):
    text = FIXTURE.read_text(encoding="utf-8").replace("SV-253449r958908_rule", "SV-253449r999999_rule")
    result = run(scratch(scratch_dir, "changed.xml", text))
    assert result.returncode == 1
    assert "WN11-SO-000100 differs" in result.stderr


def test_other_release_is_reported(scratch_dir):
    text = FIXTURE.read_text(encoding="utf-8").replace("Release: 11", "Release: 12")
    result = run(scratch(scratch_dir, "release.xml", text))
    assert result.returncode == 1
    assert "benchmark is V2R12" in result.stderr


def test_missing_rule_is_reported(scratch_dir):
    lines = [line for line in FIXTURE.read_text(encoding="utf-8").splitlines() if "WN11-CC-000326" not in line]
    result = run(scratch(scratch_dir, "missing.xml", "\n".join(lines) + "\n"))
    assert result.returncode == 1
    assert "WN11-CC-000326 is not in the benchmark" in result.stderr

@pytest.mark.parametrize("separator", ["/", "\\"])
def test_reads_manual_xml_directly_from_zip(scratch_dir, separator):
    archive = scratch_dir / "official-layout.zip"
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as output:
        output.writestr(f"nested{separator}U_MS_Windows_11_STIG_V2R11_Manual-xccdf.xml", FIXTURE.read_bytes())
        output.writestr("unrelated.xml", "<unrelated/>")
    result = run(archive)
    assert result.returncode == 0, result.stderr
    assert "identifiers and titles only" in result.stdout


def test_rejects_ambiguous_zip(scratch_dir):
    archive = scratch_dir / "ambiguous.zip"
    with zipfile.ZipFile(archive, "w") as output:
        for directory in ("first", "second"):
            output.writestr(f"{directory}/U_MS_Windows_11_STIG_V2R11_Manual-xccdf.xml", FIXTURE.read_bytes())
    result = run(archive)
    assert result.returncode == 2
    assert "exactly one" in result.stderr


def test_citations_checked_from_selected_catalog(scratch_dir):
    original = ROOT / "catalog" / "windows11-client.json"
    document = json.loads(original.read_text(encoding="utf-8"))
    citation = next(ref for check in document["checks"] for ref in check["references"]
                    if ref["framework"] == "disa-stig")
    citation["title"] += " Changed title."
    result = run(FIXTURE, "--catalog", str(scratch(scratch_dir, "changed-catalog.json", json.dumps(document))))
    assert result.returncode == 1
    assert f"{citation['requirement_id']} differs" in result.stderr


@pytest.mark.parametrize("kind", ["benchmark", "duplicate", "doctype"])
def test_rejects_invalid_benchmark(scratch_dir, kind):
    fixture = FIXTURE.read_text(encoding="utf-8")
    if kind == "benchmark":
        fixture = fixture.replace('id="Microsoft_Windows_11_STIG"', 'id="Other_Benchmark"')
    elif kind == "duplicate":
        group = next(line for line in fixture.splitlines() if "<Group" in line)
        fixture = fixture.replace("</Benchmark>", group + "\n</Benchmark>")
    else:
        fixture = fixture.replace("<Benchmark", "<!DOCTYPE Benchmark>\n<Benchmark", 1)
    result = run(scratch(scratch_dir, kind + ".xml", fixture))
    assert result.returncode == 2
    assert "Unable to verify" in result.stderr
    assert "Traceback" not in result.stderr

def test_new_references_keep_defensive_check_values_and_bsi_primary():
    catalog = json.loads((ROOT / "catalog" / "windows11-client.json").read_text(encoding="utf-8"))
    by_id = {check["id"]: check for check in catalog["checks"]}
    password, shares = by_id["GS-W11-003"], by_id["GS-W11-031"]
    assert password["evaluation"]["key"] == "MinimumPasswordAge"
    assert password["evaluation"]["operator"] == "greater_or_equal"
    assert password["evaluation"]["expected"] == 1
    assert shares["evaluation"]["name"] == "RestrictAnonymous"
    assert shares["evaluation"]["operator"] == "equals"
    assert shares["evaluation"]["expected"] == 1
    for check, citations in ((password, ["WN11-AC-000030"]), (shares, ["WN11-SO-000150"])):
        assert check["references"][0]["framework"] != "disa-stig"
        assert [ref["requirement_id"] for ref in check["references"] if ref["framework"] == "disa-stig"] == citations


def test_json_match():
    result = run(FIXTURE, "--json")
    assert result.returncode == 0
    assert result.stderr == ""
    data = json.loads(result.stdout)
    assert data == {
        "status": "match",
        "benchmark_release": "V2R11",
        "catalog_release": "V2R11",
        "citation_count": data["citation_count"],
        "problems": [],
    }
    assert data["citation_count"] > 0


def test_json_mismatch(scratch_dir):
    text = FIXTURE.read_text(encoding="utf-8").replace("Release: 11", "Release: 12")
    result = run(scratch(scratch_dir, "json-release.xml", text), "--json")
    assert result.returncode == 1
    assert result.stderr == ""
    data = json.loads(result.stdout)
    assert data["status"] == "mismatch"
    assert data["benchmark_release"] == "V2R12"
    assert data["catalog_release"] == "V2R11"
    assert data["problems"] == ["benchmark is V2R12, catalog cites V2R11"]


def test_json_invalid_input(scratch_dir):
    result = run(scratch(scratch_dir, "json-invalid.xml", "<broken>"), "--json")
    assert result.returncode == 2
    assert result.stderr == ""
    data = json.loads(result.stdout)
    assert data["status"] == "error"
    assert data["error"]


@pytest.mark.parametrize("encoding", ["utf-8-sig", "utf-16-le", "utf-16-be"])
def test_catalog_with_unicode_bom(scratch_dir, encoding):
    import codecs

    original = ROOT / "catalog" / "windows11-client.json"
    content = original.read_text(encoding="utf-8")
    prefix = {"utf-8-sig": b"", "utf-16-le": codecs.BOM_UTF16_LE, "utf-16-be": codecs.BOM_UTF16_BE}[encoding]
    path = scratch_dir / f"catalog-{encoding}.json"
    path.write_bytes(prefix + content.encode(encoding))
    result = run(FIXTURE, "--catalog", str(path), "--json")
    assert result.returncode == 0, result.stdout + result.stderr
    assert json.loads(result.stdout)["status"] == "match"


@pytest.mark.parametrize("as_json", [False, True])
def test_unknown_stig_source_identifies_exact_citation(scratch_dir, as_json):
    document = json.loads((ROOT / "catalog" / "windows11-client.json").read_bytes())
    check, citation = next((check, ref) for check in document["checks"] for ref in check["references"]
                           if ref["framework"] == "disa-stig")
    citation["source_id"] = "missing-source-example"
    catalog = scratch(scratch_dir, f"unknown-source-{as_json}.json", json.dumps(document))
    args = ["--catalog", str(catalog)]
    if as_json:
        args.append("--json")
    result = run(FIXTURE, *args)
    assert result.returncode == 2
    if as_json:
        data = json.loads(result.stdout)
        assert data["status"] == "error"
        assert result.stderr == ""
        message = data["error"]
    else:
        assert result.stdout == ""
        message = result.stderr
    assert f"Check {check['id']} cites {citation['requirement_id']}" in message
    assert "unknown catalog source 'missing-source-example'" in message


@pytest.mark.parametrize("as_json", [False, True])
def test_duplicate_catalog_field_is_rejected(scratch_dir, as_json):
    original = (ROOT / "catalog" / "windows11-client.json").read_text(encoding="utf-8")
    # Keep both values the same to ensure this is rejected even when the citations match.
    field = '"requirement_id": "WN11-AC-000030"'
    assert field in original
    content = original.replace(field, f"{field}, {field}", 1)
    catalog = scratch(scratch_dir, f"duplicate-field-{as_json}.json", content)
    result = run(FIXTURE, "--catalog", str(catalog), *(["--json"] if as_json else []))
    assert result.returncode == 2
    if as_json:
        assert result.stderr == ""
        assert json.loads(result.stdout) == {
            "status": "error",
            "error": "duplicate JSON field 'requirement_id' in catalog",
        }
    else:
        assert result.stdout == ""
        assert "duplicate JSON field 'requirement_id' in catalog" in result.stderr


@pytest.mark.parametrize("kind", ["version", "release element", "release value"])
def test_ambiguous_benchmark_release_metadata_cannot_match(scratch_dir, kind):
    fixture = FIXTURE.read_text(encoding="utf-8")
    if kind == "version":
        original = "<version>2</version>"
        replacement = original + "<version>9</version>"
    elif kind == "release element":
        original = '<plain-text id="release-info">'
        replacement = '<plain-text id="release-info">Release: 11</plain-text>' + original
    else:
        original = "Release: 11"
        replacement = "Release: 11; Release: 99"
    assert original in fixture
    benchmark = scratch(scratch_dir, "ambiguous-" + kind + ".xml", fixture.replace(original, replacement, 1))
    result = run(benchmark, "--json")
    assert result.returncode == 2, result.stdout + result.stderr
    assert result.stderr == ""
    data = json.loads(result.stdout)
    assert data["status"] == "error"
    assert "ambiguous benchmark" in data["error"]


@pytest.mark.parametrize("conflicting_version", ["WN11-AC-999999", "not-a-stig-id"])
def test_ambiguous_stig_rule_metadata_cannot_match(scratch_dir, conflicting_version):
    fixture = FIXTURE.read_text(encoding="utf-8")
    original = "<version>WN11-AC-000020</version>"
    assert original in fixture
    replacement = original + f"<version>{conflicting_version}</version>"
    benchmark = scratch(scratch_dir, "ambiguous-rule-version.xml", fixture.replace(original, replacement, 1))
    result = run(benchmark, "--json")
    assert result.returncode == 2, result.stdout + result.stderr
    assert result.stderr == ""
    data = json.loads(result.stdout)
    assert data["status"] == "error"
    assert "Rule SV-253300r1256653_rule has multiple version elements" in data["error"]


@pytest.mark.parametrize("as_json", [False, True])
def test_corrupt_deflate_reports_readable_error(tmp_path, as_json):
    archive = tmp_path / "damaged.zip"
    member = "U_MS_Windows_11_STIG_V2R11_Manual-xccdf.xml"
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as output:
        output.writestr(member, FIXTURE.read_bytes())
    with zipfile.ZipFile(archive) as source:
        offset = source.getinfo(member).header_offset
    content = bytearray(archive.read_bytes())
    name_size, extra_size = struct.unpack_from("<HH", content, offset + 26)
    # Damage only the first DEFLATE block header, keeping ZIP metadata intact.
    index = offset + 30 + name_size + extra_size
    content[index] = (content[index] & 0xF8) | 0x07
    archive.write_bytes(content)

    result = run(archive, *(["--json"] if as_json else []))
    assert result.returncode == 2, result.stderr
    if as_json:
        assert result.stderr == ""
        assert json.loads(result.stdout) == {
            "status": "error",
            "error": "cannot decompress the Windows 11 manual STIG XCCDF ZIP member",
        }
    else:
        assert result.stdout == ""
        assert "cannot decompress the Windows 11 manual STIG XCCDF ZIP member" in result.stderr
        assert "Traceback" not in result.stderr


def test_ambiguous_stig_rule_title_cannot_match(scratch_dir):
    fixture = FIXTURE.read_text(encoding="utf-8")
    rule = '<Rule id="SV-253300r1256653_rule"'
    start = fixture.index("<title>", fixture.index(rule))
    end = fixture.index("</title>", start) + len("</title>")
    benchmark = scratch(
        scratch_dir, "ambiguous-rule-title.xml",
        fixture[:end] + "<title>Conflicting rule title</title>" + fixture[end:],
    )
    result = run(benchmark, "--json")
    assert result.returncode == 2, result.stdout + result.stderr
    assert result.stderr == ""
    assert json.loads(result.stdout) == {
        "status": "error",
        "error": "Rule SV-253300r1256653_rule has conflicting titles for the same language",
    }


@pytest.mark.parametrize("language,expected", [("de", 0), ("EN", 2)])
def test_rule_title_languages_inherit_from_rule(scratch_dir, language, expected):
    fixture = FIXTURE.read_text(encoding="utf-8")
    rule = '<Rule id="SV-253300r1256653_rule"'
    fixture = fixture.replace(rule, rule + ' xml:lang="en"', 1)
    start = fixture.index("<title>", fixture.index(rule))
    end = fixture.index("</title>", start) + len("</title>")
    benchmark = scratch(
        scratch_dir, "translated-rule-title.xml",
        fixture[:end] + f'<title xml:lang="{language}">Übersetzter Titel</title>' + fixture[end:],
    )
    result = run(benchmark, "--json")
    assert result.returncode == expected, result.stdout + result.stderr
    assert result.stderr == ""
    assert json.loads(result.stdout)["status"] == ("match" if expected == 0 else "error")


def test_localized_title_order_does_not_change_citation_match(scratch_dir):
    fixture = FIXTURE.read_text(encoding="utf-8")
    rule = '<Rule id="SV-253300r1256653_rule"'
    fixture = fixture.replace(rule, rule + ' xml:lang="en"', 1)
    start = fixture.index("<title>", fixture.index(rule))
    benchmark = scratch(
        scratch_dir, "translated-first.xml",
        fixture[:start] + '<title xml:lang="de">Übersetzter Titel</title>' + fixture[start:],
    )
    result = run(benchmark, "--json")
    assert result.returncode == 0, result.stdout + result.stderr
    assert json.loads(result.stdout)["status"] == "match"


@pytest.mark.parametrize("extra,expected", [
    ('<Group id="V-253300"><Rule id="SV-999999r1_rule"><version>WN11-AC-999999</version>'
     '<title>Unrelated</title></Rule></Group>', "duplicate Group or Rule id 'V-253300'"),
    ('<Group id="V-999999"><Rule id="SV-253300r1256653_rule"><version>WN11-AC-999999</version>'
     '<title>Unrelated</title></Rule></Group>', "duplicate Group or Rule id 'SV-253300r1256653_rule'"),
    ('<Group id="V-999999"><Rule><version>WN11-AC-999999</version>'
     '<title>Unrelated</title></Rule></Group>', "Rule is missing its id"),
    ('<Group><Rule id="SV-999999r1_rule"><version>WN11-AC-999999</version>'
     '<title>Unrelated</title></Rule></Group>', "Group is missing its id"),
])
def test_ambiguous_xccdf_element_identifiers_are_rejected(scratch_dir, extra, expected):
    fixture = FIXTURE.read_text(encoding="utf-8").replace("</Benchmark>", extra + "</Benchmark>")
    result = run(scratch(scratch_dir, "ambiguous-identifiers.xml", fixture), "--json")
    assert result.returncode == 2, result.stdout + result.stderr
    assert result.stderr == ""
    data = json.loads(result.stdout)
    assert data["status"] == "error"
    assert expected in data["error"]


@pytest.mark.parametrize("release", ["11.5", "11invalid", "11-rc1", "11; Release: nonsense"])
def test_malformed_release_value_cannot_match(scratch_dir, release):
    text = FIXTURE.read_text(encoding="utf-8").replace("Release: 11", "Release: " + release)
    result = run(scratch(scratch_dir, "invalid-release.xml", text), "--json")
    assert result.returncode == 2, result.stdout + result.stderr
    assert json.loads(result.stdout)["status"] == "error"
    assert result.stderr == ""


def test_release_field_is_not_a_substring(scratch_dir):
    text = FIXTURE.read_text(encoding="utf-8").replace("Release: 11", "NotRelease: 11")
    result = run(scratch(scratch_dir, "not-release.xml", text), "--json")
    assert result.returncode == 1
    assert json.loads(result.stdout)["benchmark_release"] is None


@pytest.mark.parametrize("as_json", [False, True])
def test_root_rule_duplicate_stig_version_is_rejected(scratch_dir, as_json):
    fixture = FIXTURE.read_text(encoding="utf-8").replace(
        "</Benchmark>",
        '<Rule id="SV-999999r1_rule"><version>WN11-AC-000020</version>'
        '<title>Conflicting rule</title></Rule></Benchmark>',
    )
    result = run(scratch(scratch_dir, "root-rule.xml", fixture), *(["--json"] if as_json else []))
    assert result.returncode == 2, result.stdout + result.stderr
    if as_json:
        assert json.loads(result.stdout)["status"] == "error"
        assert "duplicate rule WN11-AC-000020" in json.loads(result.stdout)["error"]
    else:
        assert "duplicate rule WN11-AC-000020" in result.stderr


def test_unrelated_root_rule_is_allowed(scratch_dir):
    fixture = FIXTURE.read_text(encoding="utf-8").replace(
        "</Benchmark>",
        '<Rule id="SV-999999r1_rule"><version>WN11-AC-999999</version>'
        '<title>Unrelated rule</title></Rule></Benchmark>',
    )
    result = run(scratch(scratch_dir, "unrelated-root-rule.xml", fixture), "--json")
    assert result.returncode == 0, result.stdout + result.stderr


def test_misplaced_rule_cannot_hide_duplicate_stig_version(scratch_dir):
    fixture = FIXTURE.read_text(encoding="utf-8").replace(
        "</Benchmark>",
        '<Value id="V-999999"><Rule id="SV-999999r1_rule"><version>WN11-AC-000020</version>'
        '<title>Hidden rule</title></Rule></Value></Benchmark>',
    )
    result = run(scratch(scratch_dir, "misplaced-rule.xml", fixture), "--json")
    assert result.returncode == 2, result.stdout + result.stderr
    assert "Rule must be directly under Benchmark or Group" in json.loads(result.stdout)["error"]
