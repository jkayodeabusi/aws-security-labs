"""Zips the agent with its one library (boto3, for the AgentCore calls) for AgentCore Runtime: Python 3.13 on arm64. Run before terraform apply."""
import pathlib, shutil, subprocess, sys, zipfile
LAB = pathlib.Path(__file__).resolve().parents[1]
OUT = LAB / "terraform" / ".build"
LIB = OUT / "agent"
shutil.rmtree(LIB, ignore_errors=True)
LIB.mkdir(parents=True)
subprocess.run([sys.executable, "-m", "pip", "install", "-q", "--target", str(LIB), "--platform", "manylinux2014_aarch64", "--python-version", "3.13",
                "--only-binary=:all:", "--no-compile", "boto3==1.45.8"], check=True)
for f in ("main.py", "triage.py"):
    shutil.copy(LAB / "app" / "agent" / f, LIB)
with zipfile.ZipFile(OUT / "agent.zip", "w", zipfile.ZIP_DEFLATED) as z:
    for p in sorted(LIB.rglob("*")):
        if p.is_file() and "__pycache__" not in p.parts:
            i = zipfile.ZipInfo(p.relative_to(LIB).as_posix(), (2026, 1, 1, 0, 0, 0))  # a fixed date: same code, same zip
            i.external_attr, i.compress_type = 0o644 << 16, zipfile.ZIP_DEFLATED
            z.writestr(i, p.read_bytes())
print(f"  agent.zip: {(OUT / 'agent.zip').stat().st_size / 1e6:.1f} MB")
