"""The same small job on every runtime: read a claim letter, find the amounts, dates and policy numbers, and score it."""
import hashlib, json, re, time

LETTER = ("On 14 March our roof was damaged by hail. Policy HM-204417. The first quote was $4,250.00 and the second one $3,980.50. "
          "We called on 15 March and spoke to Dana. Please pay to the same account as before. ") * 300


def score(text):
    money = [float(m.replace(",", "")) for m in re.findall(r"\$([\d,]+\.\d\d)", text)]
    dates = re.findall(r"\b\d{1,2} (?:January|February|March|April|May|June)\b", text)
    policies = set(re.findall(r"\bHM-\d{6}\b", text))
    words = {}
    for w in re.findall(r"[a-z]+", text.lower()):
        words[w] = words.get(w, 0) + 1
    seal = hashlib.pbkdf2_hmac("sha256", text.encode()[:500], b"halcyon", 20000).hex()[:12]
    return {"claimed": max(money), "dates": len(dates), "policies": sorted(policies), "words": len(words), "seal": seal}


def handler(event, context):
    t = time.perf_counter()
    r = score(LETTER)
    return {**r, "ms": round((time.perf_counter() - t) * 1000, 2)}


def worker():
    """Fargate: do the job for 20 seconds, say how many fit into that time, then wait like a real service."""
    t, n = time.perf_counter(), 0
    while time.perf_counter() - t < 20:
        score(LETTER); n += 1
    print(json.dumps({"event": "bench", "jobs": n, "ms_each": round((time.perf_counter() - t) / n * 1000, 2)}), flush=True)
    while True:
        time.sleep(60)
