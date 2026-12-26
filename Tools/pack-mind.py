#!/usr/bin/env python3
"""Cuts the on-phone model into parts for a GitHub release and writes the list
of them into the app. All files are laid end to end, and every part holds the
next 256 MB of that, compressed. A part is checked against this list before use.

    python3 Tools/pack-mind.py <model folder> <folder for the parts>
"""
import concurrent.futures, hashlib, pathlib, subprocess, sys

SIZE = 256 * 1024 * 1024
model, out = map(pathlib.Path, sys.argv[1:3])
out.mkdir(parents=True, exist_ok=True)
files = sorted(p for p in model.rglob("*") if p.is_file() and not p.name.startswith("."))
sizes = [p.stat().st_size for p in files]
total = sum(sizes)


def piece(index):
    start, end, at = index * SIZE, min(total, (index + 1) * SIZE), 0
    raw, packed = out / f"part{index:02}.raw", out / f"part{index:02}.lzfse"
    with open(raw, "wb") as to:
        for path, size in zip(files, sizes):
            a, b = max(start, at), min(end, at + size)
            if a < b:
                with open(path, "rb") as f:
                    f.seek(a - at)
                    left = b - a
                    while left:
                        chunk = f.read(min(left, 1 << 22))
                        to.write(chunk)
                        left -= len(chunk)
            at += size
    subprocess.run(["compression_tool", "-encode", "-a", "lzfse", "-i", raw, "-o", packed], check=True)
    raw.unlink()
    digest = hashlib.sha256()
    with open(packed, "rb") as f:
        while chunk := f.read(1 << 22):
            digest.update(chunk)
    return packed.name, packed.stat().st_size, digest.hexdigest()


with concurrent.futures.ThreadPoolExecutor(4) as pool:
    parts = list(pool.map(piece, range(-(-total // SIZE))))
swift = pathlib.Path(__file__).parent.parent / "iOS/App/MindFiles.swift"
swift.write_text(f'''/// Written by Tools/pack-mind.py. What the on-phone model consists of, laid end
/// to end, and the parts it is downloaded in.
enum MindFiles {{
    static let release = "https://github.com/PallavAg/mobile-dive/releases/download/on-device-model-1/"
    /// Every part but the last holds this much once unpacked.
    static let size = {SIZE}
    static let files: [(path: String, size: Int)] = [
''' + "".join(f'        ("{p.relative_to(model).as_posix()}", {n}),\n' for p, n in zip(files, sizes)) + '''    ]
    static let parts: [(name: String, size: Int, sha: String)] = [
''' + "".join(f'        ("{n}", {b}, "{s}"),\n' for n, b, s in parts) + "    ]\n}\n")
print(len(parts), "parts,", round(sum(b for _, b, _ in parts) / 1e9, 2), "of", round(total / 1e9, 2), "GB")
