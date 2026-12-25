"""python -m pytest pipeline"""
from gate import sbom, split_findings, split_secrets

FIX = [{"name": "amazon:inspector:sbom_scanner:fixed_version:x", "value": "2"}]
V = lambda i, sev, cwes=None, fix=True: {"id": i, "ratings": [{"severity": sev}], "cwes": cwes, "affects": [{"ref": "a@1"}], "properties": FIX if fix else []}


def test_malware_always_blocks_and_comes_first():
    block, _ = split_findings([V("CVE-1", "critical"), V("MAL-1", "none", fix=False), V("GHSA-1", "low", [506], False)])
    assert [r[0] for r in block] == ["MALWARE", "MALWARE", "critical"]


def test_only_serious_findings_with_a_fix_block():
    block, advise = split_findings([V("A", "high"), V("B", "critical", fix=False), V("C", "medium")])
    assert [r[1] for r in block] == ["A"] and {r[1] for r in advise} == {"B", "C"}


def test_known_key_shape_blocks_and_randomness_only_advises():
    r = {"app.py": [{"line_number": 3, "type": "AWS Access Key"}, {"line_number": 4, "type": "Hex High Entropy String"}]}
    block, advise = split_secrets(r)
    assert [b[2] for b in block] == ["AWS Access Key"] and len(advise) == 1


def test_sbom_reads_pinned_lines_only():
    assert [c["purl"] for c in sbom("# x\nRequests==2.1\nfoo>=1\n")["components"]] == ["pkg:pypi/requests@2.1"]
