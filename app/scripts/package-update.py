#!/usr/bin/env python3
"""Create a deterministic release ZIP from the inventoried source tree."""
import argparse,hashlib,json,re,stat,zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
def main():
    ap=argparse.ArgumentParser();ap.add_argument("--output",required=True,type=Path)
    args=ap.parse_args()
    metadata=dict(re.findall(r"(?m)^([A-Z_]+)\s*=\s*([^\r\n]+)$",(ROOT/"app/Version.xcconfig").read_text()))
    version=metadata["MARKETING_VERSION"].strip()
    build=int(metadata["CURRENT_PROJECT_VERSION"])
    assert re.fullmatch(r"(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})",version)
    assert build>0 and metadata["PRODUCT_BUNDLE_IDENTIFIER"].strip()=="com.sylwesterdigital.error"
    # Only source/project/assets/docs/scripts/tests. Local machine configuration
    # lives outside these directories and is never discovered by this packager.
    roots=[ROOT/"app/Error",ROOT/"app/Error.xcodeproj",ROOT/"app/scripts",ROOT/"app/tests"]
    files=[ROOT/"watch-updates.sh",ROOT/"README.md",ROOT/"app/Version.xcconfig",ROOT/"app/README.md",ROOT/"app/RELEASE_NOTES.md"]
    excluded={".DS_Store","xcuserdata","__pycache__",".pytest_cache",".git","build","DerivedData",".build"}
    for root in roots:
        for p in root.rglob("*"):
            if any(part in excluded for part in p.relative_to(root).parts):continue
            if p.is_symlink():raise SystemExit(f"Refusing symlink: {p}")
            if p.is_file():
                if p.suffix.lower() not in {".swift",".metal",".plist",".entitlements",".pbxproj",".xcscheme",".json",".png",".icns",".md",".txt",".py",".sh",".xcconfig"}:
                    raise SystemExit(f"Unexpected file type: {p}")
                if any(x in p.name.lower() for x in ["credential","private_key",".env","secret"]):
                    raise SystemExit(f"Potential secret in source package: {p}")
                files.append(p)
    members={}
    for p in sorted(set(files)):
        if not p.is_file() or p.is_symlink():raise SystemExit(f"Missing or unsafe source: {p}")
        rel=p.relative_to(ROOT).as_posix();members[rel]=p.read_bytes()
    executable=sorted(rel for rel in members if rel.endswith(".sh"))
    manifest={"format":1,"product":"Error","repository":"sylwesterdigital/error-music-visualizer",
              "version":version,"build":build,"bundle_id":"com.sylwesterdigital.error","executables":executable,
              "files":{name:hashlib.sha256(data).hexdigest() for name,data in sorted(members.items())}}
    members["manifest.json"]=(json.dumps(manifest,indent=2,sort_keys=True)+"\n").encode()
    args.output.mkdir(parents=True,exist_ok=True)
    output=args.output/f"ERROR_MUSIC_VISUALIZER_RELEASE_v{version}.zip"
    with zipfile.ZipFile(output,"x",compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for name,data in sorted(members.items()):
            info=zipfile.ZipInfo(name,date_time=(2026,12,29,0,0,0))
            info.create_system=3
            info.external_attr=(stat.S_IFREG|(0o755 if name in executable else 0o644))<<16
            info.compress_type=zipfile.ZIP_DEFLATED
            z.writestr(info,data)
    print(output.resolve())
if __name__=="__main__":main()
