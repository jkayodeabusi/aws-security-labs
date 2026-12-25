import importlib
import os

import pytest


def load(**env):
    os.environ.update({"RELEASE": "", "BREAK": "0", **env})
    import estimate
    return importlib.reload(estimate)


def test_estimate():
    assert load(RELEASE="2.0.0").estimate("CLM-1234", "hail") == {
        "claim": "CLM-1234", "damage": "hail", "estimate_usd": 1850, "release": "2.0.0"}


def test_bad_claim_is_rejected():
    with pytest.raises(ValueError):
        load().estimate("1234", "hail")


def test_faulty_release_only_fails_on_hail():
    faulty = load(BREAK="1")
    assert faulty.estimate("CLM-1234", "bumper")["estimate_usd"] == 760
    with pytest.raises(RuntimeError):
        faulty.estimate("CLM-1234", "hail")
