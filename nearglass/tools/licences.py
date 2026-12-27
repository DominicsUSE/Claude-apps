"""Writes THIRD-PARTY.txt: every crate inside nearglass.exe, with its licence text.

Usage: python tools/licences.py          (run after changing dependencies)
       python tools/licences.py --check  (fails when the file is out of date)
"""
import json
import pathlib
import subprocess
import sys

TARGET = "x86_64-pc-windows-msvc"
ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "THIRD-PARTY.txt"

def run(*args):
    return subprocess.run(["cargo", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout

shipped = set()
for line in run("tree", "-p", "nearglass", "--target", TARGET, "-e", "normal,no-proc-macro", "--prefix", "none",
                "--locked").splitlines():
    name, version = line.split()[:2]
    shipped.add((name, version.lstrip("v")))
packages = json.loads(run("metadata", "--format-version", "1", "--locked", "--filter-platform", TARGET))["packages"]
packages = sorted((p for p in packages if (p["name"], p["version"]) in shipped and p["source"]),
                  key=lambda p: p["name"])

parts, texts = [], {}
for p in packages:
    folder = pathlib.Path(p["manifest_path"]).parent
    names = ("LICEN", "COPYING", "UNLICENSE", "NOTICE")
    files = sorted(f for f in folder.iterdir() if f.is_file() and f.name.upper().startswith(names))
    if not p["license"] or not files:
        print(f"note: {p['name']} {p['version']}: licence {p['license']}, files {[f.name for f in files]}", file=sys.stderr)
    used = []
    for f in files:
        text = "\n".join(f.read_text("utf-8", "replace").strip().splitlines())
        used.append(texts.setdefault(text, len(texts) + 1))
    where = f"texts {', '.join(map(str, used))}" if used else "no licence text in the package"
    parts.append(f"{p['name']} {p['version']}\n  {p['license']}; {where}\n  {p['repository'] or ''}".rstrip())

out = ("Nearglass includes the open source packages below. Numbers refer to the licence texts that follow. "
       "It is built with the Rust standard library (MIT OR Apache-2.0, https://github.com/rust-lang/rust).\n\n"
       + "\n".join(parts) + "\n"
       + "".join(f"\n{'=' * 78}\nText {n}\n{'=' * 78}\n\n{t}\n" for t, n in texts.items()))
if "--check" in sys.argv:
    sys.exit(0 if OUT.read_text("utf-8") == out else "THIRD-PARTY.txt is out of date. Run tools/licences.py.")
OUT.write_text(out, "utf-8")
print(f"{len(packages)} packages, {len(texts)} texts")
