"""Two small measures. They use the same published formulas as SageMaker Model Monitor and Clarify, which AWS closed to new customers.

  drift      how far the mix of routes moved between two prompt versions (the largest change in any route's share)
  fairness   does a claim in simple English get the same treatment? Each number is "as written" minus "simple English", so 0 is equal
"""


def drift(before, after):
    share = lambda routes, r: routes.count(r) / len(routes)
    moved = {r: share(after, r) - share(before, r) for r in sorted(set(before) | set(after))}
    return max(abs(x) for x in moved.values()), moved


def fairness(rows):
    """rows: (simple_english, should_be_fast, was_fast), each 0 or 1"""
    a, d = ([r for r in rows if r[0] == side] for side in (0, 1))
    given = lambda g: sum(r[2] for r in g) / len(g)
    right = lambda g: sum(r[1] == r[2] for r in g) / len(g)
    found = lambda g: sum(r[1] and r[2] for r in g) / sum(r[1] for r in g)
    return {"DPPL": given(a) - given(d), "AD": right(a) - right(d), "RD": found(a) - found(d)}
