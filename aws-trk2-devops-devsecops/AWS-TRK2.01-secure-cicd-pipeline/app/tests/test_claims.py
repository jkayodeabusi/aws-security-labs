from claims_api.server import claim_status


def test_known_claim():
    assert claim_status("CLM-1001") == (200, {"claim": "CLM-1001", "status": "approved"})


def test_unknown_claim():
    assert claim_status("CLM-9999")[0] == 404


def test_bad_claim_id_is_rejected():
    assert claim_status("../etc/passwd")[0] == 400
    assert claim_status("CLM-12")[0] == 400
