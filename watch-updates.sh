#!/bin/bash
# Error Music Visualizer · trusted local update ZIPs -> notarized GitHub releases.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd -P)"
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"
for candidate in python3.14 python3.13 python3.12 python3.11 python3.10 python3; do
  if command -v "$candidate" >/dev/null && "$candidate" -c 'import sys; assert sys.version_info >= (3,10)' 2>/dev/null; then
    exec "$candidate" -B - "$ROOT" "$@" <<'ERROR_WATCHER_PY'
from __future__ import annotations
import argparse, datetime, fcntl, hashlib, json, os, plistlib, re, shlex, shutil, signal, stat, subprocess, sys, tempfile, time, zipfile
from pathlib import Path

WATCHER_VERSION="1.1.0"
SPARKLE_MARKER="app/scripts/sparkle-release.py"
ROOT=Path(sys.argv[1]).resolve()
STATE=ROOT/".error-release"
UPDATES=ROOT/"updates"
DIST=ROOT/"dist"
CONFIG=STATE/"config.json"
REPO="sylwesterdigital/error-music-visualizer"
REMOTE="git@github.com:"+REPO+".git"
NAMES=re.compile(r"ERROR_MUSIC_VISUALIZER_RELEASE_v((?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5}))\.zip\Z")
HASH=re.compile(r"[0-9a-f]{64}\Z")
REQUIRED={"watch-updates.sh","README.md","app/Version.xcconfig","app/Error.xcodeproj/project.pbxproj",
          "app/Error.xcodeproj/xcshareddata/xcschemes/Error.xcscheme","app/Error/Sources/main.swift",
          "app/Error/Sources/VideoExporter.swift","app/Error/Sources/ApplicationIdentity.swift",
          "app/Error/Sources/NativeSmokeTest.swift","app/Error/Info.plist","app/Error/Error.entitlements",
          "app/scripts/build-release.sh","app/RELEASE_NOTES.md"}
IGNORES=["/updates/","/.error-release/","/dist/","**/xcuserdata/","*.xcuserstate",".DS_Store","/app/.build/","/app/build/"]
MAX_ZIP=100*1024*1024
MAX_EXPANDED=256*1024*1024
MAX_FILES=4000
AGENT_LABEL="com.sylwesterdigital.error.release-watcher"
ENV={**os.environ,"GIT_TERMINAL_PROMPT":"0","GH_PROMPT_DISABLED":"1"}
os.umask(0o077)

class Failure(RuntimeError): pass
def need(condition,message):
    if not condition: raise Failure(message)
def stamp():return datetime.datetime.now().astimezone().isoformat(timespec="seconds")
def log(message):
    line=f"{stamp()}  {message}"
    print(line,flush=True)
    if STATE.is_dir():
        with (STATE/"watch.log").open("a",encoding="utf-8") as f: f.write(line+"\n")
def atomic(path,data,mode=0o600):
    path.parent.mkdir(parents=True,exist_ok=True)
    fd,temp=tempfile.mkstemp(prefix="."+path.name+".",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as file:
            file.write(data);file.flush();os.fsync(file.fileno())
        os.chmod(temp,mode);os.replace(temp,path)
    finally:
        if os.path.exists(temp):os.unlink(temp)
def write_json(path,value):atomic(path,(json.dumps(value,indent=2,sort_keys=True)+"\n").encode())
def read_json(path,default=None):
    if not path.exists(): return default
    return json.loads(path.read_text(encoding="utf-8"))
def hash_bytes(b):return hashlib.sha256(b).hexdigest()
def digest(path):
    h=hashlib.sha256()
    with path.open("rb") as f:
        for v in iter(lambda:f.read(1024*1024),b""):h.update(v)
    return h.hexdigest()
def vt(v):return tuple(int(x) for x in v.split("."))
def run(args,*,check=True,capture=True,cwd=ROOT,timeout=180,env=None):
    args=[str(a) for a in args]
    out=subprocess.run(args,cwd=cwd,text=True,stdout=subprocess.PIPE if capture else None,stderr=subprocess.PIPE if capture else None,
                       env={**ENV,**(env or {})},stdin=subprocess.DEVNULL,timeout=timeout)
    if check and out.returncode:
        detail=(out.stderr or out.stdout or "").strip()[-3000:]
        raise Failure(f"{shlex.join(args[:5])} failed ({out.returncode}): {detail}")
    return out
def git(*args,check=True,capture=True,timeout=180):return run(["git",*args],check=check,capture=capture,timeout=timeout)
def gh(*args,check=True,capture=True,timeout=180):return run(["gh",*args,"--repo",REPO],check=check,capture=capture,timeout=timeout)
def head():
    r=git("rev-parse","--verify","HEAD",check=False)
    return r.stdout.strip() if not r.returncode else None
def remote_main():
    r=git("ls-remote","--heads","origin","refs/heads/main")
    return r.stdout.split()[0] if r.stdout.strip() else None
def remote_tag_commit(tag):
    r=git("ls-remote","--tags","origin",f"refs/tags/{tag}",f"refs/tags/{tag}^{{}}")
    lines={parts[1]:parts[0] for line in r.stdout.splitlines() if len(parts:=line.split())==2}
    return lines.get(f"refs/tags/{tag}^{{}}") or lines.get(f"refs/tags/{tag}")
def git_file(ref,path):
    if not ref:return None
    r=subprocess.run(["git","show",f"{ref}:{path}"],cwd=ROOT,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=ENV)
    return r.stdout if r.returncode==0 else None
def validate_root():
    need(ROOT.is_dir(),"Repository directory missing")
    actual=git("rev-parse","--show-toplevel").stdout.strip()
    need(Path(actual).resolve()==ROOT,"Place watch-updates.sh at the repository root")
    branch=git("symbolic-ref","--short","HEAD",check=False)
    need(branch.returncode==0 and branch.stdout.strip()=="main","Switch to the main branch before running the watcher")
    origin=git("remote","get-url","origin").stdout.strip()
    allowed={REMOTE,"ssh://git@github.com/"+REPO+".git","https://github.com/"+REPO+".git","https://github.com/"+REPO}
    need(origin in allowed,f"origin must be {REMOTE}; found {origin}")
def init_local():
    validate_root()
    for folder in [STATE,UPDATES,DIST,STATE/"jobs",UPDATES/"processed"]:
        need(not folder.is_symlink(),f"Release directory must not be a symlink: {folder}")
        folder.mkdir(parents=True,exist_ok=True)
    exclude=Path(git("rev-parse","--git-path","info/exclude").stdout.strip())
    if not exclude.is_absolute():exclude=ROOT/exclude
    existing=exclude.read_text() if exclude.exists() else ""
    additions=[line for line in IGNORES if line not in existing.splitlines()]
    if additions: atomic(exclude,(existing.rstrip()+"\n# Error release watcher (local only)\n"+"\n".join(additions)+"\n").encode(),0o644)

def allowed_path(name):
    if not isinstance(name,str) or len(name)>320 or not re.fullmatch(r"[A-Za-z0-9_.@\-/]+",name):return False
    if name.startswith("/") or "\\" in name or ":" in name:return False
    parts=name.split("/")
    if any(x in ("",".","..") for x in parts):return False
    if any(x.lower() in (".git",".ssh","updates",".error-release","dist","xcuserdata","__pycache__",".env") for x in parts):return False
    return name in {"watch-updates.sh","README.md","manifest.json"} or name.startswith("app/")
def manifest_check(manifest,version=None):
    need(isinstance(manifest,dict) and manifest.get("format")==1 and manifest.get("product")=="Error","Invalid release manifest format or product")
    need(manifest.get("repository")==REPO,"Manifest targets a different repository")
    v=manifest.get("version")
    need(isinstance(v,str) and bool(re.fullmatch(r"(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})",v)),"Invalid semantic version")
    need(version is None or version==v,"ZIP filename and manifest version differ")
    need(type(manifest.get("build")) is int and 0<manifest["build"]<=2147483647,"Invalid build number")
    need(manifest.get("bundle_id")=="com.sylwesterdigital.error","Unexpected bundle ID")
    files=manifest.get("files")
    need(isinstance(files,dict) and 0<len(files)<=MAX_FILES,"Invalid manifest file list")
    need(REQUIRED<=set(files),"Required source files are missing")
    for name,sha in files.items():
        need(allowed_path(name) and name!="manifest.json",f"Forbidden manifest member: {name}")
        need(isinstance(sha,str) and bool(HASH.fullmatch(sha)),f"Invalid SHA-256: {name}")
    need(len({n.casefold() for n in files})==len(files),"Case-insensitive path collision")
    ex=manifest.get("executables")
    need(isinstance(ex,list) and all(isinstance(x,str) and x in files for x in ex),"Invalid executable list")
    need({"watch-updates.sh","app/scripts/build-release.sh"}<=set(ex),"Required release scripts must be executable")
    return manifest
def validate_zip(path,extract=None):
    m=NAMES.fullmatch(path.name)
    need(m is not None,"Expected ERROR_MUSIC_VISUALIZER_RELEASE_vX.Y.Z.zip")
    need(path.is_file() and not path.is_symlink(),"ZIP must be an ordinary local file")
    need(path.stat().st_size<=MAX_ZIP,"ZIP exceeds size limit")
    with zipfile.ZipFile(path) as z:
        entries=z.infolist();need(len(entries)<=MAX_FILES+100,"Too many ZIP entries")
        names={};folded=set();expanded=0
        for info in entries:
            name=info.filename.rstrip("/") if info.is_dir() else info.filename
            need(name.startswith("app/") or name=="app" or allowed_path(name),f"Forbidden archive member: {name}")
            need(allowed_path(name) or (info.is_dir() and name=="app"),f"Unsafe path: {name}")
            need(name.casefold() not in folded,f"Duplicate or case-colliding archive path: {name}");folded.add(name.casefold())
            mode=(info.external_attr>>16)&0xffff
            kind=stat.S_IFMT(mode)
            need(kind in (0,stat.S_IFDIR if info.is_dir() else stat.S_IFREG),"Archive includes a symlink or special file")
            need(not (info.flag_bits&1),"Encrypted ZIP entries are not supported")
            if info.is_dir():continue
            expanded+=info.file_size
            need(expanded<=MAX_EXPANDED,"ZIP expands beyond size limit")
            names[name]=info
        need("manifest.json" in names,"Missing manifest.json")
        need(names["manifest.json"].file_size<=2*1024*1024,"Manifest too large")
        def unique_pairs(pairs):
            obj={}
            for k,v in pairs:
                need(k not in obj,f"Duplicate manifest JSON key: {k}");obj[k]=v
            return obj
        manifest=manifest_check(json.loads(z.read(names["manifest.json"]),object_pairs_hook=unique_pairs),m.group(1))
        files=manifest["files"]
        need(set(names)==set(files)|{"manifest.json"},"ZIP file list differs from manifest")
        for name in names:
            parts=name.split("/")
            need(not any("/".join(parts[:i]) in names for i in range(1,len(parts))),f"ZIP file/directory collision: {name}")
        for name,sha in files.items():
            data=z.read(names[name]);need(hash_bytes(data)==sha,f"Checksum mismatch: {name}")
        config=z.read(names["app/Version.xcconfig"]).decode()
        entries2=dict(re.findall(r"(?m)^([A-Z_]+)\s*=\s*([^\r\n]+)$",config))
        need(entries2.get("MARKETING_VERSION","").strip()==manifest["version"],"Xcode marketing version mismatch")
        need(entries2.get("CURRENT_PROJECT_VERSION","").strip()==str(manifest["build"]),"Xcode build number mismatch")
        need(entries2.get("PRODUCT_BUNDLE_IDENTIFIER","").strip()==manifest["bundle_id"],"Xcode bundle ID mismatch")
        if extract:
            need(not extract.exists(),"Refusing to overwrite an existing staging source")
            extract.mkdir(parents=True)
            for name,info in names.items():
                target=extract/name
                atomic(target,z.read(info),0o755 if name in manifest["executables"] else 0o644)
            for shell in ["watch-updates.sh","app/scripts/build-release.sh"]:
                run(["/bin/bash","-n",extract/shell],cwd=extract)
        return manifest

def identities():
    r=run(["security","find-identity","-v","-p","codesigning"])
    return re.findall(r'([A-Fa-f0-9]{40}) "(Developer ID Application: [^"]+)"',r.stdout)
def preflight(config,sparkle=False):
    need(sys.platform=="darwin","Release building/signing requires your Mac; Linux is only for ZIP checks")
    for tool in ["git","gh","xcodebuild","xcrun","codesign","security","hdiutil"]:
        need(shutil.which(tool),f"Required tool is missing: {tool}")
    run(["xcodebuild","-version"])
    run(["xcrun","--find","notarytool"])
    need(config and config.get("identity") and config.get("notary_profile"),"Run ./watch-updates.sh --configure first")
    matches=identities()
    need(any(h.upper()==config["identity"].upper() or n==config["identity"] for h,n in matches),"Configured Developer ID Application certificate/private key not available")
    run(["xcrun","notarytool","history","--keychain-profile",config["notary_profile"]],timeout=120)
    run(["gh","auth","status","--hostname","github.com"])
    # gh auth and exact Git origin are checked separately; confirm repo visibility.
    r=run(["gh","api",f"repos/{REPO}"],check=False)
    need(r.returncode==0,"GitHub CLI cannot access the target repository; check gh auth status")
    data=json.loads(r.stdout)
    need(data.get("full_name","").casefold()==REPO.casefold(),"Unexpected GitHub repository")
    if sparkle:need(data.get("private") is False and data.get("visibility","public")=="public","Sparkle needs publicly downloadable GitHub Releases. Repository is not public; no visibility change was made.")
    permissions=data.get("permissions") or {}
    if permissions:need(permissions.get("push") or permissions.get("admin"),"GitHub account does not have push permission")
def configure(args):
    need(sys.platform=="darwin","Configure signing on the Mac, not the Ubuntu server")
    init_local()
    matches=identities();need(matches,"No valid Developer ID Application certificate and private key found. Create/import the certificate in Xcode and Keychain first.")
    profile=args.profile or "ErrorNotary"
    if args.identity:
        found=[(h,n) for h,n in matches if h.upper()==args.identity.upper() or n==args.identity]
        need(len(found)==1,"--identity must identify exactly one valid Developer ID Application certificate")
    elif len(matches)==1:found=matches
    else:
        print("Choose Developer ID Application identity:")
        for i,(h,n) in enumerate(matches,1):print(f"  {i}. {n} [{h}]")
        with open("/dev/tty","r+") as tty:
            tty.write("Identity number: ");tty.flush();choice=tty.readline().strip()
        need(choice.isdigit() and 1<=int(choice)<=len(matches),"No valid identity selected")
        found=[matches[int(choice)-1]]
    fingerprint,name=found[0]
    status=run(["xcrun","notarytool","history","--keychain-profile",profile],check=False)
    if status.returncode:
        print(f"Create/update Apple's Keychain profile '{profile}'. Use the account's app-specific password or API credentials in the Apple prompt; nothing is written to the repository.")
        with open("/dev/tty","r+") as tty:
            result=subprocess.run(["xcrun","notarytool","store-credentials",profile],stdin=tty,stdout=tty,stderr=tty)
        need(result.returncode==0,"notarytool credential setup failed")
        run(["xcrun","notarytool","history","--keychain-profile",profile])
    write_json(CONFIG,{"identity":fingerprint,"identity_name":name,"notary_profile":profile})
    log(f"Configured: {name}; Keychain profile {profile}")
    log("Checking GitHub CLI authentication")
    if run(["gh","auth","status","--hostname","github.com"],check=False).returncode:
        print("Run gh auth login --hostname github.com, then start the watcher.")
    else: log("GitHub CLI authenticated")
def status():
    print(f"Error watcher {WATCHER_VERSION}\nRepository: {ROOT}\nExpected origin: {REMOTE}")
    cfg=read_json(CONFIG,{})
    print("Signing:",cfg.get("identity_name","not configured"))
    print("Notary profile:",cfg.get("notary_profile","not configured"))
    print("Incoming updates:",UPDATES)
    if (ROOT/"manifest.json").is_file():
        try: print("Installed source version:",json.loads((ROOT/"manifest.json").read_text())["version"])
        except Exception:pass
    for job in sorted((STATE/"jobs").glob("*/transaction.json")) if (STATE/"jobs").exists() else []:
        state=read_json(job,{})
        print(state.get("version"),state.get("phase"),state.get("commit","")[:12])
    failed=read_json(STATE/"failures.json",{})
    for name,why in failed.items(): print(f"Failed {name[:12]}: {why}")

def dirty_paths():
    r=git("status","--porcelain=v1","-z","--untracked-files=all")
    entries=r.stdout.split("\0");paths=[];i=0
    while i<len(entries):
        entry=entries[i];i+=1
        if not entry:continue
        code=entry[:2];name=entry[3:]
        need(not ("U" in code or code in ("AA","DD")),"Resolve merge conflicts before releasing")
        paths.append(name)
        if "R" in code or "C" in code:
            if i<len(entries):paths.append(entries[i]);i+=1
    return paths
def check_clean(base,source,manifest,recover=False,old=None):
    allowed=set(manifest["files"])|{"manifest.json"}
    if old:allowed|=set(old["files"])
    for rel in dirty_paths():
        path=ROOT/rel
        if rel=="watch-updates.sh" and path.is_file() and not path.is_symlink() and digest(path)==manifest["files"][rel]:
            continue
        need(recover and rel in allowed,f"Working tree contains local changes: {rel}. Commit or stash your own changes first.")
        need(not path.is_symlink(),f"Refusing to replace symbolic link {rel}")
        old_bytes=git_file(base,rel)
        if path.exists():
            need(path.is_file(),f"Unexpected directory: {rel}")
            data=path.read_bytes();expected=(source/rel).read_bytes() if (source/rel).is_file() else None
            need(data==old_bytes or data==expected,f"Unrelated edit during release: {rel}")
        else:
            need(rel not in manifest["files"] or old_bytes is not None,f"Unexpected deleted file: {rel}")
def installed_manifest(base):
    raw=git_file(base,"manifest.json")
    if not raw:return None
    return manifest_check(json.loads(raw))
def no_symlink_path(path):
    relative=path.relative_to(ROOT)
    for part in [ROOT/Path(*relative.parts[:i]) for i in range(1,len(relative.parts)+1)]:
        need(not part.is_symlink(),f"Unsafe symlink in working tree: {part}")
def check_ownership(source,manifest,old):
    oldfiles=set(old["files"]) if old else set()
    for rel,sha in manifest["files"].items():
        p=ROOT/rel;no_symlink_path(p)
        if p.exists() and rel not in oldfiles:
            need(p.is_file(),f"Refusing to overwrite directory: {rel}")
            if digest(p)==sha:continue
            # Accept the blank README created by GitHub when initializing the new repo.
            if rel=="README.md" and p.read_text(errors="replace").strip().lower() in {"# error-music-visualizer","# error"}:continue
            raise Failure(f"Refusing to overwrite an unmanaged file: {rel}")
    no_symlink_path(ROOT/"manifest.json")
    if not old and (ROOT/"manifest.json").exists():
        need((ROOT/"manifest.json").read_bytes()==(source/"manifest.json").read_bytes(),"Existing unmanaged manifest.json")
def install_source(source,manifest,old):
    for rel in sorted(set(old["files"] if old else {})-set(manifest["files"])):
        target=ROOT/rel;no_symlink_path(target)
        if target.is_file():target.unlink()
    for rel in sorted(manifest["files"]):
        mode=0o755 if rel in manifest["executables"] else 0o644
        atomic(ROOT/rel,(source/rel).read_bytes(),mode)
    atomic(ROOT/"manifest.json",(source/"manifest.json").read_bytes(),0o644)
    git("add","-A","--","app","watch-updates.sh","README.md","manifest.json")
def file_check(artifacts,version,source=None,manifest=None):
    name=f"Error-{version}-universal.dmg"
    dmg=artifacts/name;sha=artifacts/(name+".sha256")
    need(dmg.is_file() and sha.is_file() and not dmg.is_symlink() and not sha.is_symlink(),"Build did not produce release assets")
    expected=f"{digest(dmg)}  {name}"
    need(sha.read_text().strip()==expected,"DMG checksum verification failed")
    for fname in ["notary-app.json","notary-dmg.json"]:
        data=read_json(artifacts/fname,{})
        need(data.get("status")=="Accepted",f"Missing accepted Apple notarization record: {fname}")
    if manifest and SPARKLE_MARKER in manifest["files"]:
        helper=source/SPARKLE_MARKER
        result=run([sys.executable,helper,"validate","--output",artifacts,"--version",version,"--build",manifest["build"]],cwd=source)
        names=json.loads(result.stdout)
        need(isinstance(names,list) and len(names)>=3 and len(names)==len(set(names)),"Invalid Sparkle asset inventory")
        need({"appcast.xml","sparkle-info.json",f"Error-{version}-update.zip"}<=set(names),"Sparkle release assets missing")
        for name in names:
            need(isinstance(name,str) and bool(re.fullmatch(r"[A-Za-z0-9_.-]+",name)) and name not in (".",".."),"Unsafe Sparkle asset name")
            need((artifacts/name).is_file() and not (artifacts/name).is_symlink(),"Missing Sparkle asset")
        return dmg,sha,*(artifacts/name for name in names)
    return dmg,sha
def release_view(tag):
    r=gh("release","view",tag,"--json","isDraft,assets,url,tagName",check=False)
    if r.returncode==0:return json.loads(r.stdout)
    if "not found" in (r.stderr or "").lower() or "http 404" in (r.stderr or "").lower():return None
    raise Failure(f"Cannot query GitHub release: {(r.stderr or '').strip()}")
def verify_remote_asset(tag,asset,local):
    need(asset.get("size")==local.stat().st_size,f"Published asset size differs: {local.name}")
    known=asset.get("digest")
    if known:
        need(known=="sha256:"+digest(local),f"Published asset digest differs: {local.name}")
    else:
        with tempfile.TemporaryDirectory(prefix="error-asset-") as tmp:
            gh("release","download",tag,"--pattern",local.name,"--dir",tmp,timeout=1800)
            need(digest(Path(tmp)/local.name)==digest(local),f"Published asset hash differs: {local.name}")
def publish_release(tag,version,source,assets):
    existing=release_view(tag)
    if existing is None:
        gh("release","create",tag,"--verify-tag","--draft","--title",f"Error {version}",
           "--notes-file",source/"app/RELEASE_NOTES.md",timeout=180)
        existing=release_view(tag)
    need(existing is not None and existing.get("tagName")==tag,"Missing expected GitHub release")
    listed={item["name"]:item for item in existing.get("assets",[])}
    for local in assets:
        if local.name in listed:verify_remote_asset(tag,listed[local.name],local);continue
        need(existing.get("isDraft"),"Existing published release lacks an expected asset; refusing to modify it")
        gh("release","upload",tag,local,timeout=1800)
    current=release_view(tag)
    need(current is not None,"Release vanished after asset upload")
    uploaded={item["name"]:item for item in current.get("assets",[])}
    for local in assets:
        need(local.name in uploaded,f"GitHub upload missing {local.name}")
        need(uploaded[local.name].get("size")==local.stat().st_size,f"Uploaded {local.name} size mismatch")
        verify_remote_asset(tag,uploaded[local.name],local)
    if current.get("isDraft"):gh("release","edit",tag,"--draft=false","--latest")
    live=release_view(tag)
    need(live is not None and not live.get("isDraft"),"Release was not published")
    if any(a.name=="appcast.xml" for a in assets):
        log("Verify publicly accessible latest Sparkle feed")
        feed=next(a for a in assets if a.name=="appcast.xml")
        url=f"https://github.com/{REPO}/releases/latest/download/appcast.xml"
        with tempfile.TemporaryDirectory(prefix="error-feed-") as tmp:
            dest=Path(tmp)/"appcast.xml"
            for attempt in range(6):
                result=run(["curl","-fLsS","--max-time","30","-o",dest,url],check=False,timeout=40)
                if result.returncode==0 and dest.is_file() and digest(dest)==digest(feed):break
                time.sleep(5)
            else:raise Failure("Release is published but the public latest appcast is not yet available or differs. Retry to verify; published assets will not be overwritten.")
    return live.get("url",f"https://github.com/{REPO}/releases/tag/{tag}")
def archive_zip(path,sha):
    if not path.exists():return
    need(digest(path)==sha,"Incoming ZIP changed during build. It was left untouched.")
    dest=UPDATES/"processed"/path.name
    if dest.exists():
        need(digest(dest)==sha,"Processed archive name already exists with different content")
        path.unlink()
    else:os.replace(path,dest)
def process(path):
    checksum=digest(path)
    checked=validate_zip(path)
    need(digest(path)==checksum,"Update changed during validation")
    ver=checked["version"];tag="v"+ver
    job=STATE/"jobs"/(tag+"-"+checksum[:16]);job.mkdir(parents=True,exist_ok=True)
    journal=job/"transaction.json"
    config=read_json(CONFIG)
    transaction=read_json(journal)
    source=job/"source";artifacts=job/"artifacts"
    if transaction and transaction.get("phase")=="published":
        archive_zip(path,checksum);return
    sparkle=SPARKLE_MARKER in checked["files"]
    preflight(config,sparkle)
    # Refuse changed source/branch before the long build. Recovery uses the exact same archive and journal.
    git("fetch","--tags","origin",timeout=300)
    if not transaction:
        current=head();remote=remote_main()
        need(remote is None or current==remote,"Local main must match origin/main. Pull/resolve changes before release.")
        old=installed_manifest(current)
        if old:
            need(vt(ver)>vt(old["version"]),f"Update {ver} is not newer than {old['version']}")
            need(checked["build"]>old["build"],"Build number must increase")
            need(SPARKLE_MARKER not in old["files"] or sparkle,"Cannot publish a non-Sparkle release over the public update feed")
        need(remote_tag_commit(tag) is None,f"Version tag {tag} already exists on GitHub")
        need(git("rev-parse","-q","--verify","refs/tags/"+tag,check=False).returncode!=0,f"Local tag {tag} already exists")
        if source.exists():shutil.rmtree(source)
        checked=validate_zip(path,source)
        need(digest(path)==checksum,"ZIP changed while staging")
        check_clean(current,source,checked)
        check_ownership(source,checked,old)
        transaction={"version":ver,"zip_sha256":checksum,"base":current,"remote_base":remote,"phase":"validated"}
        write_json(journal,transaction)
    else:
        need(transaction.get("zip_sha256")==checksum,"Journal belongs to a different archive")
        need(source.is_dir(),"Validated staging source missing; preserve job and investigate")
        for rel,expected in checked["files"].items():
            need((source/rel).is_file() and digest(source/rel)==expected,f"Staged release file changed: {rel}")
        need(json.loads((source/"manifest.json").read_text())==checked,"Staged manifest changed")
    old=installed_manifest(transaction.get("base"))
    previous_sparkle=old["version"] if old and SPARKLE_MARKER in old["files"] else ""
    def phase(name,**extra):
        transaction.update(phase=name,**extra);write_json(journal,transaction)
    if transaction["phase"]=="validated":
        check_clean(transaction.get("base"),source,checked)
        need(head()==transaction.get("base"),"Local source changed after staging")
        need(remote_main()==transaction.get("remote_base"),"Remote main changed after staging")
        # Use a fresh build directory on failure, retain old logs for diagnosis.
        if artifacts.exists():
            artifacts.rename(job/("failed-build-"+str(time.time_ns())))
        artifacts.mkdir()
        log(f"Build and notarize Error {ver}")
        build_log=artifacts/"build.log"
        with build_log.open("w",encoding="utf-8") as out:
            proc=subprocess.Popen(["/bin/bash",str(source/"app/scripts/build-release.sh"),"--output",str(artifacts)],
                 cwd=source,env={**ENV,"ERROR_SIGN_IDENTITY":config["identity"],"ERROR_NOTARY_PROFILE":config["notary_profile"],"ERROR_PYTHON":sys.executable,"ERROR_RELEASE_STATE":str(STATE),
                 "ERROR_PREVIOUS_SPARKLE_VERSION":previous_sparkle,"ERROR_SPARKLE_PUBLISH":"1"},
                 stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,bufsize=1,start_new_session=True)
            try:
                for line in proc.stdout:
                    print(line,end="",flush=True);out.write(line);out.flush()
                need(proc.wait()==0,f"Native build/signing/notarization failed; see {build_log}")
            except BaseException:
                if proc.poll() is None:
                    os.killpg(proc.pid,signal.SIGTERM)
                    try:proc.wait(timeout=10)
                    except subprocess.TimeoutExpired:os.killpg(proc.pid,signal.SIGKILL);proc.wait()
                raise
        file_check(artifacts,ver,source,checked);phase("built")
    assets=file_check(artifacts,ver,source,checked)
    # Commit only after successful native compile, smoke test, notarization and verification.
    if transaction["phase"] in ("built","applying"):
        base=transaction.get("base");current=head()
        if current!=base:
            # Crash after commit but before persisting its ID: recover iff exact manifest and parent match.
            raw=git_file(current,"manifest.json")
            parent=git("rev-parse","HEAD^",check=False)
            parent_sha=parent.stdout.strip() if parent.returncode==0 else None
            need(raw==(source/"manifest.json").read_bytes() and parent_sha==base,"Unexpected new local commit; no release pushed")
            for rel,sha in checked["files"].items():need(hash_bytes(git_file(current,rel) or b"")==sha,f"Recovered commit differs: {rel}")
            phase("committed",commit=current)
        else:
            need(remote_main()==transaction.get("remote_base"),"Remote main changed during build; pull/resolve before retrying")
            check_clean(base,source,checked,recover=transaction["phase"]=="applying",old=old)
            if transaction["phase"]=="built":
                check_ownership(source,checked,old);phase("applying")
            log(f"Commit validated source for Error {ver}")
            install_source(source,checked,old)
            git("commit","-m",f"Release Error {tag}",capture=False,timeout=300)
            phase("committed",commit=head())
    commit=transaction.get("commit")
    need(commit and head()==commit,"Local main changed since release commit")
    need(not dirty_paths(),"Working tree changed after release commit")
    if transaction["phase"]=="committed":
        local=git("rev-parse","-q","--verify",f"refs/tags/{tag}^{{commit}}",check=False)
        if local.returncode:git("tag","-a",tag,"-m",f"Error {ver}",commit)
        else:need(local.stdout.strip()==commit,"Version tag points to different source")
        existing=remote_tag_commit(tag)
        if existing is None:
            log(f"Push main and {tag} atomically")
            git("push","--atomic","origin","HEAD:refs/heads/main",f"refs/tags/{tag}",capture=False,timeout=600)
        else:need(existing==commit,"Remote version tag points to different source")
        need(remote_tag_commit(tag)==commit,"GitHub tag does not match release commit")
        phase("pushed")
    if transaction["phase"]=="pushed":
        log(f"Publish verified release assets for {tag}")
        url=publish_release(tag,ver,source,assets)
        for asset in assets:
            # Fixed-name Sparkle assets are archived by version; DMG and checksum
            # keep their historical local paths for existing workflows.
            folder=DIST if asset.name in {assets[0].name,assets[1].name} else DIST/tag
            need(not folder.is_symlink(),"Unsafe local distribution path")
            folder.mkdir(parents=True,exist_ok=True)
            dest=folder/asset.name
            if dest.exists():need(digest(dest)==digest(asset),f"Local dist asset conflicts: {dest}")
            else:
                temp=dest.with_name("."+dest.name+".partial")
                shutil.copy2(asset,temp);os.replace(temp,dest)
        phase("published",url=url)
        log(f"RELEASE PUBLISHED: {url}")
        log(f"Installable DMG: {DIST/assets[0].name}")
    archive_zip(path,checksum)

def candidates():
    return sorted((p for p in UPDATES.iterdir() if p.is_file() and NAMES.fullmatch(p.name)),key=lambda p:vt(NAMES.fullmatch(p.name).group(1)))
def stable(path,seconds=2):
    first=path.stat();time.sleep(seconds)
    if not path.exists():return False
    second=path.stat()
    return first.st_size==second.st_size and first.st_mtime_ns==second.st_mtime_ns
def install_agent(remove=False):
    need(sys.platform=="darwin","LaunchAgents are macOS only")
    init_local()
    dest=Path.home()/"Library/LaunchAgents"/(AGENT_LABEL+".plist")
    domain=f"gui/{os.getuid()}"
    run(["launchctl","bootout",domain+"/"+AGENT_LABEL],check=False)
    if remove:
        if dest.exists():dest.unlink()
        log("LaunchAgent removed");return
    need(CONFIG.is_file(),"Configure signing first")
    plist={"Label":AGENT_LABEL,"ProgramArguments":["/bin/bash",str(ROOT/"watch-updates.sh"),"--watch"],
           "WorkingDirectory":str(ROOT),"RunAtLoad":True,"KeepAlive":True,"ThrottleInterval":15,
           "StandardOutPath":str(STATE/"launchd.log"),"StandardErrorPath":str(STATE/"launchd.log")}
    atomic(dest,plistlib.dumps(plist),0o644)
    run(["launchctl","bootstrap",domain,dest])
    log(f"LaunchAgent installed: {dest}")
def main():
    parser=argparse.ArgumentParser(prog="watch-updates.sh",description="Error release watcher — signed/notarized macOS builds and GitHub Releases")
    action=parser.add_mutually_exclusive_group()
    action.add_argument("--watch",action="store_true",help="Watch updates/ continuously (default)")
    action.add_argument("--once",action="store_true",help="Process ready updates and exit")
    action.add_argument("--configure",action="store_true",help="Choose Developer ID identity and Keychain profile")
    action.add_argument("--check-zip",type=Path,metavar="ZIP",help="Validate ZIP/manifest without building or publishing")
    action.add_argument("--status",action="store_true")
    action.add_argument("--install-agent",action="store_true",help="Run watcher automatically at login")
    action.add_argument("--uninstall-agent",action="store_true")
    parser.add_argument("--identity",help="Developer ID Application common name or SHA-1 (configure)")
    parser.add_argument("--profile",help="notarytool Keychain profile name (configure)")
    parser.add_argument("--retry",action="store_true",help="Retry previously failed unchanged ZIPs; resume journals")
    parser.add_argument("--interval",type=float,default=3.0,help="Polling interval in seconds")
    parser.add_argument("--version",action="version",version=WATCHER_VERSION)
    args=parser.parse_args(sys.argv[2:])
    if args.check_zip:
        m=validate_zip(args.check_zip.resolve());print(f"VALID Error {m['version']} (build {m['build']}), {len(m['files'])} verified files");return 0
    if args.status:status();return 0
    if args.configure:configure(args);return 0
    if args.install_agent or args.uninstall_agent:install_agent(args.uninstall_agent);return 0
    need(sys.platform=="darwin","Build on your macOS development machine. Use --check-zip on other systems.")
    init_local()
    need(CONFIG.exists(),"First run ./watch-updates.sh --configure")
    lock=(STATE/"watch.lock").open("a")
    try:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    except BlockingIOError:raise Failure("Another Error watcher is already running")
    failures=read_json(STATE/"failures.json",{})
    if args.retry:failures={};write_json(STATE/"failures.json",failures)
    watcher_digest=digest(ROOT/"watch-updates.sh")
    log(f"Watcher {WATCHER_VERSION} ready: {UPDATES}")
    try:
        while True:
            failed_this_cycle=False
            for path in candidates():
                if not stable(path):continue
                sha=digest(path)
                if sha in failures:
                    failed_this_cycle=True
                    break
                try:
                    log(f"Processing {path.name}");process(path)
                    if sha in failures:failures.pop(sha);write_json(STATE/"failures.json",failures)
                    if digest(ROOT/"watch-updates.sh")!=watcher_digest:
                        log("Verified watcher update installed from the release package")
                        if args.once:return 0
                        lock.close()
                        os.execv("/bin/bash",["bash",str(ROOT/"watch-updates.sh"),"--watch","--interval",str(args.interval)])
                except Exception as exc:
                    failed_this_cycle=True
                    failures[sha]=str(exc);write_json(STATE/"failures.json",failures)
                    log(f"FAILED {path.name}: {exc}\nZIP retained. Fix the issue, then run --once --retry. Published assets are never overwritten.")
                    # Do not release a newer update over a failed/incomplete transaction.
                    break
            if args.once:return 1 if failed_this_cycle or any(digest(p) in failures for p in candidates()) else 0
            time.sleep(max(1,args.interval))
    except KeyboardInterrupt:
        log("Watcher stopped");return 130
    finally:lock.close()

if __name__=="__main__":
    try:raise SystemExit(main())
    except (Failure,subprocess.SubprocessError,OSError,ValueError,zipfile.BadZipFile) as exc:
        print(f"ERROR: {exc}",file=sys.stderr);raise SystemExit(1)
ERROR_WATCHER_PY
  fi
done
echo "Python 3.10+ is required to run the developer release watcher." >&2
exit 1
