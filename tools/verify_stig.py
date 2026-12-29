"""Verify the shipped catalog's STIG citations against a local DISA ZIP or XCCDF."""
from __future__ import annotations

import argparse
import json
import re
import sys
import xml.etree.ElementTree as ET
import zipfile
import zlib
from pathlib import Path, PurePosixPath

DEFAULT_CATALOG = Path(__file__).resolve().parents[1] / "catalog" / "windows11-client.json"
MAX_XML_BYTES = 16 * 1024 * 1024
MANUAL_XML = re.compile(r"U_MS_Windows_11_STIG_V\d+R\d+_Manual-xccdf\.xml", re.IGNORECASE)
NAMESPACES = ("http://checklists.nist.gov/xccdf/1.1", "http://checklists.nist.gov/xccdf/1.2")


class NoDoctype(ET.TreeBuilder):
    def doctype(self, name, pubid, system):
        raise ValueError("XCCDF must not contain a DOCTYPE declaration")


def xml_bytes(path: Path) -> bytes:
    if path.suffix.casefold() == ".zip":
        with zipfile.ZipFile(path) as archive:
            members = [
                m for m in archive.infolist()
                if not m.is_dir() and MANUAL_XML.fullmatch(PurePosixPath(m.filename.replace("\\", "/")).name)
            ]
            if len(members) != 1:
                raise ValueError("ZIP must contain exactly one Windows 11 manual STIG XCCDF file")
            member = members[0]
            if member.file_size > MAX_XML_BYTES:
                raise ValueError("XCCDF exceeds the 16 MiB size limit")
            try:
                with archive.open(member) as stream:
                    content = stream.read(MAX_XML_BYTES + 1)
            except zlib.error as error:
                raise ValueError("cannot decompress the Windows 11 manual STIG XCCDF ZIP member") from error
    else:
        with path.open("rb") as stream:
            content = stream.read(MAX_XML_BYTES + 1)
    if len(content) > MAX_XML_BYTES:
        raise ValueError("XCCDF exceeds the 16 MiB size limit")
    return content


def read_benchmark(path: Path) -> tuple[str, dict]:
    root = ET.fromstring(xml_bytes(path), ET.XMLParser(target=NoDoctype()))
    namespace = next((ns for ns in NAMESPACES if root.tag == f"{{{ns}}}Benchmark"), None)
    if not namespace or root.get("id") != "Microsoft_Windows_11_STIG":
        raise ValueError("expected a Microsoft Windows 11 STIG XCCDF benchmark")
    ns = {"x": namespace}
    versions = root.findall("x:version", ns)
    releases = root.findall("x:plain-text[@id='release-info']", ns)
    if len(versions) > 1 or len(releases) > 1:
        raise ValueError("ambiguous benchmark version or release-info")
    version = (versions[0].text or "").strip() if versions else ""
    release = (releases[0].text or "") if releases else ""
    matches = re.findall(r"(?<![\w-])Release:\s*([^\s;]*)", release)
    if len(matches) > 1:
        raise ValueError("ambiguous benchmark release-info: multiple Release values")
    if matches and not re.fullmatch(r"[0-9]+", matches[0]):
        raise ValueError("benchmark release-info contains an invalid Release value")
    label = f"V{version}R{matches[0]}" if version.isascii() and version.isdigit() and matches else ""
    xml_lang = "{http://www.w3.org/XML/1998/namespace}lang"
    locales = {root: root.get(xml_lang, "").lower()}
    for parent in root.iter():
        for child in parent:
            locales[child] = child.get(xml_lang, locales[parent]).lower()
    # Group and Rule identifiers must identify one element, even when a
    # duplicate element has a different (or uncited) STIG version.
    seen_ids = set()
    for element in root.iter():
        if element.tag not in (f"{{{namespace}}}Group", f"{{{namespace}}}Rule"):
            continue
        identifier = element.get("id")
        if not identifier or not identifier.strip():
            raise ValueError(f"{element.tag.rsplit('}', 1)[-1]} is missing its id")
        if identifier in seen_ids:
            raise ValueError(f"duplicate Group or Rule id {identifier!r} in benchmark")
        seen_ids.add(identifier)
    rules = {}
    # XCCDF also permits Rules directly under Benchmark. They have no
    # Group identifier, but their STIG version still participates in
    # duplicate detection and must not silently disappear from the index.
    indexed_rules = set()
    for group in [root, *root.findall(".//x:Group", ns)]:
        for rule in group.findall("x:Rule", ns):
            indexed_rules.add(rule)
            rule_versions = rule.findall("x:version", ns)
            if len(rule_versions) > 1:
                raise ValueError(f"Rule {rule.get('id', '(unknown)')} has multiple version elements")
            stig_id = (rule_versions[0].text or "").strip() if rule_versions else ""
            if not stig_id.startswith("WN11-"):
                continue
            if stig_id in rules:
                raise ValueError(f"duplicate rule {stig_id} in benchmark")
            titles = rule.findall("x:title", ns)
            by_locale = {}
            for element in titles:
                locale = locales[element]
                value = (element.text or "").strip()
                if by_locale.setdefault(locale, value) != value:
                    raise ValueError(f"Rule {rule.get('id', '(unknown)')} has conflicting titles for the same language")
            # A citation can use any title explicitly present in the XCCDF.
            # Ordering translated titles must not change identifier verification.
            title_values = tuple(sorted(set(by_locale.values())))
            group_id = "" if group is root else group.get("id", "")
            rules[stig_id] = (group_id, rule.get("id", ""), title_values)
    if any(rule not in indexed_rules for rule in root.findall(".//x:Rule", ns)):
        raise ValueError("Rule must be directly under Benchmark or Group")
    return label, rules


def unique_catalog_fields(pairs: list[tuple[str, object]]) -> dict[str, object]:
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON field {key!r} in catalog")
        result[key] = value
    return result


def catalog_references(path: Path) -> tuple[str, dict]:
    document = json.loads(path.read_bytes(), object_pairs_hook=unique_catalog_fields)
    try:
        sources = {}
        for source in document["catalog"]["sources"]:
            source_id = source["id"]
            if source_id in sources:
                raise ValueError(f"duplicate catalog source {source_id}")
            sources[source_id] = source
        versions = set()
        expected = {}
        for check in document["checks"]:
            for ref in check["references"]:
                if ref["framework"] != "disa-stig":
                    continue
                source_id = ref["source_id"]
                if source_id not in sources:
                    raise ValueError(
                        f"Check {check.get('id', 'unknown')} cites {ref.get('requirement_id', 'unknown')} "
                        f"with unknown catalog source {source_id!r}"
                    )
                source = sources[source_id]
                version = source["version"]
                if not isinstance(version, str) or not re.fullmatch(r"V\d+R\d+", version):
                    raise ValueError("STIG source version must have the form V2R11")
                versions.add(version)
                ref_id = ref["requirement_id"]
                citation = (ref["group_id"], ref["rule_id"], ref["title"])
                if (not isinstance(ref_id, str) or not re.fullmatch(r"WN11-[A-Z0-9]+-[0-9]{6}", ref_id)
                        or not all(isinstance(part, str) and part.strip() for part in citation)):
                    raise ValueError("catalog contains an invalid Windows 11 STIG citation")
                if ref_id in expected and expected[ref_id] != citation:
                    raise ValueError(f"conflicting catalog citations for {ref_id}")
                expected[ref_id] = citation
    except (KeyError, TypeError) as error:
        raise ValueError("catalog is missing required STIG citation data or a cited source") from error
    if not expected or len(versions) != 1:
        raise ValueError("catalog must cite exactly one Windows 11 STIG release")
    return versions.pop(), expected


def compare(label: str, rules: dict, expected_label: str, expected_rules: dict) -> list[str]:
    problems = []
    if label != expected_label:
        problems.append(f"benchmark is {label or 'unknown'}, catalog cites {expected_label}")
    for stig_id, expected in sorted(expected_rules.items()):
        actual = rules.get(stig_id)
        if actual is None:
            problems.append(f"{stig_id} is not in the benchmark")
        elif actual[:2] != expected[:2] or expected[2] not in actual[2]:
            problems.append(f"{stig_id} differs: benchmark {actual}, catalog {expected}")
    return problems


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("xccdf", type=Path, help="Local Windows 11 STIG ZIP or extracted manual XCCDF XML")
    parser.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG, help="Catalog JSON to verify (UTF-8 or UTF-16)")
    parser.add_argument("--json", action="store_true", help="Write one JSON result to stdout")
    args = parser.parse_args(argv)
    try:
        expected_label, expected_rules = catalog_references(args.catalog)
        label, rules = read_benchmark(args.xccdf)
    except (OSError, ValueError, ET.ParseError, zipfile.BadZipFile, RuntimeError) as error:
        if args.json:
            print(json.dumps({"status": "error", "error": str(error)}))
        else:
            print(f"Unable to verify STIG references: {error}", file=sys.stderr)
        return 2
    problems = compare(label, rules, expected_label, expected_rules)
    if args.json:
        print(json.dumps({
            "status": "mismatch" if problems else "match",
            "benchmark_release": label or None,
            "catalog_release": expected_label,
            "citation_count": len(expected_rules),
            "problems": problems,
        }))
        return 1 if problems else 0
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        return 1
    print(f"{len(expected_rules)} STIG references match {label} (identifiers and titles only)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
