"""Rebuild the small Windows-x64 inference environment from upstream binary distributions."""
import argparse
import hashlib
import json
import shutil
import urllib.request
import zipfile
from pathlib import Path, PurePosixPath

HERE = Path(__file__).resolve().parent
CRT_DLLS = ("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll", "msvcp140_1.dll",
            "msvcp140_2.dll", "msvcp140_atomic_wait.dll", "concrt140.dll")

def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as data:
        for block in iter(lambda: data.read(1024 * 1024), b""):
            value.update(block)
    return value.hexdigest()

def artifact(entry, cache):
    path = cache / entry["name"]
    if not path.is_file():
        stage = path.with_suffix(".download")
        try:
            with urllib.request.urlopen(entry["url"], timeout=120) as connection, stage.open("wb") as out:
                shutil.copyfileobj(connection, out)
            if digest(stage) != entry["sha256"]:
                raise RuntimeError("SHA-256 mismatch: " + entry["name"])
            stage.replace(path)
        finally:
            if stage.exists():
                stage.unlink()
    if digest(path) != entry["sha256"]:
        raise RuntimeError("SHA-256 mismatch: " + entry["name"])
    return path

def needed(name):
    components = PurePosixPath(name).parts
    if not components or components[0].endswith(".data"):
        return False
    if name.endswith((".pyi", ".lib")) or any(part in {"tests", "__pycache__"} for part in components):
        return False
    if name.startswith(("cv2/data/haarcascade_", "cv2/opencv_videoio_ffmpeg",
                        "numpy/core/include/", "numpy/doc/", "numpy/f2py/src/")):
        return False
    if name.startswith("onnxruntime/") and len(components) > 2 and components[1] != "capi":
        return False
    return True

def unpack(archive, out, wheel):
    with zipfile.ZipFile(archive) as z:
        for item in z.infolist():
            parts = PurePosixPath(item.filename).parts
            if PurePosixPath(item.filename).is_absolute() or ".." in parts:
                raise RuntimeError("Unsafe archive member")
            if not item.is_dir() and (not wheel or needed(item.filename)):
                z.extract(item, out)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True, help="Empty directory, or this runtime's root")
    parser.add_argument("--cache", type=Path, required=True, help="Build-time download cache")
    parser.add_argument("--crt-dir", type=Path, required=True, help="Visual Studio x64 Microsoft.VC143.CRT Redist directory")
    args = parser.parse_args()
    args.cache.mkdir(parents=True, exist_ok=True)
    packages = args.out / "packages"
    packages.mkdir(parents=True, exist_ok=True)
    for entry in json.loads((HERE / "artifacts.json").read_text(encoding="utf-8-sig")):
        wheel = entry["name"].endswith(".whl")
        unpack(artifact(entry, args.cache), packages if wheel else args.out, wheel)
    # CPython isolated mode; never import packages from the caller's profile or system-wide installation.
    (args.out / "python311._pth").write_text("python311.zip\n.\npackages\n", encoding="ascii")
    for name in CRT_DLLS:
        shutil.copyfile(args.crt_dir / name, args.out / name)

if __name__ == "__main__":
    main()

