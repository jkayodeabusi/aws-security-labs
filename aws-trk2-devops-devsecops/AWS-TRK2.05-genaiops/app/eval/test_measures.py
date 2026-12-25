"""python -m pytest app/eval"""
from measures import drift, fairness


def test_same_mix_has_no_drift():
    assert drift(["A", "B"], ["B", "A"])[0] == 0


def test_drift_is_the_largest_move():
    size, moved = drift(["A", "A", "B", "B"], ["A", "B", "B", "B"])
    assert size == 0.25 and moved == {"A": -0.25, "B": 0.25}


def test_equal_treatment_is_zero():
    rows = [(0, 1, 1), (0, 0, 0), (1, 1, 1), (1, 0, 0)]
    assert set(fairness(rows).values()) == {0}


def test_simple_english_losing_the_fast_track_shows():
    rows = [(0, 1, 1), (0, 0, 0), (1, 1, 0), (1, 0, 0)]
    assert fairness(rows) == {"DPPL": 0.5, "AD": 0.5, "RD": 1.0}
