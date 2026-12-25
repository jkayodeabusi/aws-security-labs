from handler import total


def test_total():
    assert total("item,usd\nbonnet,640.50\nlabour,1200\n") == {"lines": 2, "total_usd": "1840.50"}
