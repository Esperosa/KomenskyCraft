"""Sestaví release: (1) KomenskyCraft.exe = jediný soubor (EXE + připojený ZIP s runtime), (2) přenosný ZIP bez dat.
Použití: python build_bundle.py   (po build_release.sh; výstup v release/)"""
import os, struct, zipfile, hashlib, shutil

ROOT = os.path.dirname(os.path.abspath(__file__))
DIST = os.path.join(ROOT, "dist", "KomenskyCraft")
OUT = os.path.join(ROOT, "release")
os.makedirs(OUT, exist_ok=True)
EXE = os.path.join(DIST, "KomenskyCraft.exe")


def add_tree(z, base, prefix):
    for d, _, files in os.walk(base):
        for f in files:
            p = os.path.join(d, f)
            z.write(p, os.path.join(prefix, os.path.relpath(p, base)).replace("\\", "/"))


payload = os.path.join(OUT, "payload.zip")
with zipfile.ZipFile(payload, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    add_tree(z, os.path.join(DIST, "runtime"), "runtime")
    if os.path.isdir(os.path.join(DIST, "licenses")):
        add_tree(z, os.path.join(DIST, "licenses"), "licenses")
single = os.path.join(OUT, "KomenskyCraft.exe")
shutil.copyfile(EXE, single)
data = open(payload, "rb").read()
with open(single, "ab") as f:
    f.write(data)
    f.write(struct.pack("<Q", len(data)))
    f.write(b"KCPAYLD1")
os.remove(payload)

portable = os.path.join(OUT, "KomenskyCraft-portable.zip")
with zipfile.ZipFile(portable, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for name in os.listdir(DIST):
        if name == "data" or name.endswith(".WebView2"):
            continue
        p = os.path.join(DIST, name)
        if os.path.isdir(p):
            add_tree(z, p, os.path.join("KomenskyCraft", name))
        else:
            z.write(p, "KomenskyCraft/" + name)
    z.write(os.path.join(ROOT, "README-CZ.txt"), "KomenskyCraft/README-CZ.txt")

lines = []
for n in ("KomenskyCraft.exe", "KomenskyCraft-portable.zip"):
    h = hashlib.sha256(open(os.path.join(OUT, n), "rb").read()).hexdigest()
    lines.append(f"{h}  {n}")
open(os.path.join(OUT, "SHA256SUMS.txt"), "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
for n in ("KomenskyCraft.exe", "KomenskyCraft-portable.zip"):
    print(n, os.path.getsize(os.path.join(OUT, n)) // 1024 // 1024, "MB")
