"""Ask a zone's own name server directly (no resolver, no registrar needed), with the DNSSEC OK bit set.
Standard library only.  python scripts/dnsq.py <name> <type> <name-server-host>
Prints each answer record's type and data; RRSIG and DNSKEY records show that the zone is signed."""
import random, socket, struct, sys

TYPES = {1: "A", 2: "NS", 5: "CNAME", 6: "SOA", 46: "RRSIG", 48: "DNSKEY", 43: "DS", 28: "AAAA"}
CODES = {v: k for k, v in TYPES.items()}


def qname(name):
    return b"".join(bytes([len(p)]) + p.encode() for p in name.rstrip(".").split(".")) + b"\0"


def read_name(msg, i):
    labels, jumped, end = [], False, None
    while True:
        n = msg[i]
        if n == 0:
            i += 1
            break
        if n & 0xC0 == 0xC0:
            if not jumped:
                end = i + 2
            i, jumped = ((n & 0x3F) << 8) | msg[i + 1], True
            continue
        labels.append(msg[i + 1:i + 1 + n].decode())
        i += 1 + n
    return ".".join(labels), (end if jumped else i)


def query(name, rtype, server, timeout=4.0):
    qid = random.randint(0, 65535)
    hdr = struct.pack(">HHHHHH", qid, 0x0000, 1, 0, 0, 1)  # RD off: ask the authoritative server itself
    q = qname(name) + struct.pack(">HH", CODES[rtype], 1)
    opt = b"\0" + struct.pack(">HHIH", 41, 4096, 0x00008000, 0)  # EDNS0 with the DO (DNSSEC OK) bit
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(timeout)
    s.sendto(hdr + q + opt, (socket.gethostbyname(server), 53))
    msg = s.recv(8192)
    _, flags, qd, an, ns, ar = struct.unpack(">HHHHHH", msg[:12])
    i = 12
    for _ in range(qd):
        _, i = read_name(msg, i)
        i += 4
    out = []
    for _ in range(an):
        rname, i = read_name(msg, i)
        t, _, ttl, ln = struct.unpack(">HHIH", msg[i:i + 10])
        i += 10
        rd = msg[i:i + ln]
        if t == 1:
            data = socket.inet_ntoa(rd)
        elif t in (5, 2):
            data = read_name(msg, i)[0]
        elif t == 46:
            covered, alg, labels, ottl, exp, inc, tag = struct.unpack(">HBBIIIH", rd[:18])
            data = f"covers {TYPES.get(covered, covered)} · algorithm {alg} · key tag {tag}"
        elif t == 48:
            fl, proto, alg = struct.unpack(">HBB", rd[:4])
            data = f"flags {fl} ({'KSK' if fl == 257 else 'ZSK'}) · algorithm {alg}"
        else:
            data = rd.hex()[:40]
        out.append({"name": rname, "type": TYPES.get(t, t), "ttl": ttl, "data": data})
        i += ln
    return {"server": server, "aa": bool(flags & 0x0400), "rcode": flags & 0xF, "answers": out}


if __name__ == "__main__":
    import json
    print(json.dumps(query(sys.argv[1], sys.argv[2], sys.argv[3]), indent=2))
