import pytest
import app


def test_rate():
    assert app.rate("hail")["usd"] == 1850


def test_unknown_damage_is_refused_before_any_call():
    for f in (app.rate, app.estimate, app.assist):
        with pytest.raises(ValueError):
            f("http://169.254.169.254")


def test_each_mode_only_serves_its_own_routes():
    assert "/rate" not in app.ROUTES["claims"] and "/assist" not in app.ROUTES["rates"] and not app.ROUTES["portal"]
