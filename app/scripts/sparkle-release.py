#!/usr/bin/env python3
"""Pinned Sparkle distribution, Keychain-backed update signing and feed checks."""
from __future__ import annotations
import argparse, base64, hashlib, html, json, os, plistlib, re, shutil, subprocess, sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

SPARKLE_VERSION = "2.11.1"
SPARKLE_REPO = "sparkle-project/Sparkle"
REPO = "sylwesterdigital/error-music-visualizer"
ACCOUNT = "com.sylwesterdigital.error"
FEED = f"https://github.com/{REPO}/releases/latest/download/appcast.xml"
NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
HASH = re.compile(r"[0-9a-f]{64}\Z")

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024*1024), b""):
            h.update(chunk)
    return h.hexdigest()

def call(*args, capture=False, check=True):
    return subprocess.run([str(a) for a in args], check=check, text=True,
                          stdout=subprocess.PIPE if capture else None)

def public_key(value):
    require(isinstance(value,str), "Invalid Sparkle public key")
    try:
        raw = base64.b64decode(value, validate=True)
    except ValueError:
        raise RuntimeError("Invalid Sparkle public key encoding")
    require(len(raw)==32 and base64.b64encode(raw).decode()==value,
            "Expected a canonical 32-byte EdDSA public key")
    return value

def download(repo, tag, filename, directory):
    directory.mkdir(parents=True, exist_ok=True)
    call("gh", "release", "download", tag, "--repo", repo, "--pattern", filename, "--dir", directory)
    path = directory/filename
    require(path.is_file() and not path.is_symlink(), f"Missing downloaded asset {filename}")
    return path

def previous_release(work, version):
    if not version:
        return None
    path = download(REPO, "v"+version, "sparkle-info.json", work/"previous")
    meta = json.loads(path.read_text())
    require(meta.get("version")==version and meta.get("bundle_id")==ACCOUNT,
            "Previous Sparkle metadata does not match the installed release")
    public_key(meta.get("public_key"))
    name = f"Error-{version}-update.zip"
    sha = meta.get("assets",{}).get(name)
    require(isinstance(sha,str) and HASH.fullmatch(sha), "Previous Sparkle archive hash missing")
    archive = download(REPO, "v"+version, name, work/"previous")
    require(digest(archive)==sha, "Previous published update archive checksum mismatch")
    return meta

def discover_distribution(dist):
    """Select a real universal macOS framework and a complete signing-tool directory.

    Sparkle archives may contain a standalone framework, an XCFramework slice,
    both, or wrapper directories. Debug symbols, sidecar files and incomplete
    bundles must not count as additional framework installations.
    """
    dist = dist.resolve()
    def inside(path):
        try:
            resolved = path.resolve(strict=True)
            return resolved if resolved.is_relative_to(dist) else None
        except (OSError, RuntimeError):
            return None

    def framework_rank(path):
        relative = path.relative_to(dist)
        names = relative.parts
        if len(names) == 1:
            rank = 0
        elif len(names) >= 3 and names[-3] == "Sparkle.xcframework" and names[-2] == "macos-arm64_x86_64":
            rank = 1
        elif not any(n.endswith((".xcframework", ".dSYM", ".app")) for n in names[:-1]):
            rank = 2
        else:
            rank = 3
        return (rank, len(names), relative.as_posix())

    candidates = sorted(dist.rglob("Sparkle.framework"), key=framework_rank)
    rejected = []
    seen = set()
    framework = None
    for candidate in candidates:
        rel = candidate.relative_to(dist)
        if any(part == "__MACOSX" or part.endswith(".dSYM") for part in rel.parts):
            continue
        actual = inside(candidate)
        if actual is None or not actual.is_dir() or actual in seen:
            continue
        seen.add(actual)
        binary = actual/"Versions/B/Sparkle"
        helper = actual/"Versions/B/Autoupdate"
        updater = actual/"Versions/B/Updater.app/Contents/MacOS/Updater"
        # Check the framework is suitable for linking and contains the helpers
        # required by the non-sandboxed release. Don't select dSYM bundles.
        if not all(inside(p) and p.is_file() for p in
                   (binary, helper, updater, actual/"Modules/module.modulemap")):
            rejected.append(f"{rel}: missing executable, module map or updater helper")
            continue
        if call("xcrun", "lipo", binary, "-verify_arch", "arm64", "x86_64", capture=True, check=False).returncode:
            rejected.append(f"{rel}: missing a required macOS architecture")
            continue
        framework = actual
        break

    # Prefer the distribution's public bin directory, then a wrapped bin
    # directory. Never mix tools from separate folders or debug-symbol trees.
    required = ("generate_keys", "generate_appcast", "sign_update")
    tool_dirs = sorted({p.parent for p in dist.rglob("generate_keys")},
                       key=lambda p: (p != dist/"bin", p.name != "bin", len(p.relative_to(dist).parts), str(p)))
    tools = None
    for candidate in tool_dirs:
        if any(part == "__MACOSX" or part.endswith(".dSYM") for part in candidate.relative_to(dist).parts):
            continue
        actual = inside(candidate)
        if actual is not None and all(inside(actual/tool) and (actual/tool).is_file()
                                      and os.access(actual/tool, os.X_OK) for tool in required):
            tools = actual
            break

    if framework is None or tools is None:
        frameworks_found = ", ".join(str(p.relative_to(dist)) for p in candidates) or "(none)"
        tools_found = ", ".join(str(p.relative_to(dist)) for p in tool_dirs) or "(none)"
        problems = "; ".join(rejected) or "(none)"
        raise RuntimeError("Unable to select a complete Sparkle distribution. "
                           f"Framework candidates: {frameworks_found}. "
                           f"Tool directories: {tools_found}. Rejected frameworks: {problems}")
    print(f"Selected Sparkle framework: {framework.relative_to(dist)}", flush=True)
    print(f"Selected Sparkle tools: {tools.relative_to(dist)}", flush=True)
    return framework, tools

def prepare(args):
    state = args.state/"sparkle"
    state.mkdir(parents=True,exist_ok=True,mode=0o700)
    cache = state/"cache"
    cache.mkdir(exist_ok=True)
    args.work.mkdir(parents=True,exist_ok=True)
    name = f"Sparkle-{SPARKLE_VERSION}.tar.xz"
    release = json.loads(call("gh","api",f"repos/{SPARKLE_REPO}/releases/tags/{SPARKLE_VERSION}",capture=True).stdout)
    require(release.get("tag_name")==SPARKLE_VERSION and not release.get("draft") and not release.get("prerelease"),
            "Unexpected Sparkle release metadata")
    assets = [a for a in release.get("assets",[]) if a.get("name")==name]
    require(len(assets)==1,"Pinned official Sparkle binary is missing")
    expected = assets[0].get("digest","")
    require(isinstance(expected,str) and expected.startswith("sha256:") and HASH.fullmatch(expected[7:]),
            "GitHub did not provide the SHA-256 digest for the pinned Sparkle archive")
    archive = cache/name
    if not archive.exists():
        with tempfile.TemporaryDirectory(dir=cache) as temp:
            src=download(SPARKLE_REPO,SPARKLE_VERSION,name,Path(temp))
            require(digest(src)==expected[7:],"Sparkle distribution SHA-256 mismatch")
            os.replace(src,archive)
    require(archive.is_file() and not archive.is_symlink() and digest(archive)==expected[7:],
            "Cached Sparkle distribution checksum mismatch; remove the invalid cached archive")
    dist=args.work/"distribution"
    dist.mkdir()
    call("tar","-xf",archive,"-C",dist)
    framework,tools=discover_distribution(dist)
    keytool=tools/"generate_keys"
    # Redistribute Sparkle's exact versioned license alongside the framework.
    licenses=[p for p in dist.iterdir() if p.is_file() and p.name.upper().startswith("LICENSE")]
    if licenses:
        license_data=licenses[0].read_bytes()
    else:
        license_json=json.loads(call("gh","api",f"repos/{SPARKLE_REPO}/license?ref={SPARKLE_VERSION}",capture=True).stdout)
        license_data=base64.b64decode(license_json["content"])
    require(len(license_data)>100,"Sparkle license text missing")
    (args.work/"Sparkle-LICENSE.txt").write_bytes(license_data)
    prev=previous_release(args.work,args.previous_version)
    saved=state/"public-key.txt"
    pinned=saved.read_text().strip() if saved.exists() else None
    if pinned is not None: public_key(pinned)
    if prev is not None:
        require(pinned is None or pinned==prev["public_key"],"Local and published Sparkle keys disagree")
        pinned=prev["public_key"]
    def current():
        result=call(keytool,"--account",ACCOUNT,"-p",capture=True,check=False)
        return public_key(result.stdout.strip()) if result.returncode==0 else None
    key=current()
    if key is None:
        require(pinned is None,"Existing Sparkle private key unavailable in Keychain. Restore the original key; never generate a replacement.")
        print("Creating Error's permanent Sparkle EdDSA key in your login Keychain",flush=True)
        call(keytool,"--account",ACCOUNT)
        key=current()
    require(key is not None and (pinned is None or key==pinned),"Sparkle Keychain key does not match existing releases")
    if not saved.exists():
        saved.write_text(key+"\n")
        saved.chmod(0o600)
    (args.work/"framework-path.txt").write_text(str(framework))
    (args.work/"tools-path.txt").write_text(str(tools))
    (args.work/"public-key.txt").write_text(key)
    print(f"Sparkle {SPARKLE_VERSION}: verified distribution and update identity",flush=True)

def configure_plist(args):
    key=public_key((args.work/"public-key.txt").read_text())
    data=plistlib.loads(args.plist.read_bytes())
    data.update(SUFeedURL=FEED, SUPublicEDKey=key, SUEnableAutomaticChecks=True,
                SUAllowsAutomaticUpdates=False, SUAutomaticallyUpdate=False,
                SUScheduledCheckInterval=21600, SUVerifyUpdateBeforeExtraction=True,
                SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True,
                SUAllowsPackageUpdates=False)
    args.plist.write_bytes(plistlib.dumps(data,fmt=plistlib.FMT_XML))

def enclosure_assets(folder,version,build):
    """Verify the signed feed references only actual, versioned release assets."""
    feed=folder/"appcast.xml"
    raw=feed.read_bytes()
    root=ET.fromstring(raw)
    channel=root.find("channel")
    require(channel is not None,"Appcast channel missing")
    require(channel.findtext(NS+"bundleIdentifier")==ACCOUNT,"Appcast bundle identifier missing or incorrect")
    items=channel.findall("item")
    require(len(items)==1,"Expected exactly one current update in the appcast")
    item=items[0]
    main=item.find("enclosure")
    require(main is not None,"Appcast enclosure missing")
    require((item.findtext(NS+"version") or main.get(NS+"version"))==str(build),"Incorrect appcast build")
    require((item.findtext(NS+"shortVersionString") or main.get(NS+"shortVersionString"))==version,"Incorrect appcast marketing version")
    prefix=f"https://github.com/{REPO}/releases/download/v{version}/"
    names=[]
    for enclosure in item.iter("enclosure"):
        url=enclosure.get("url","")
        require(url.startswith(prefix),"Unexpected appcast download URL")
        name=url[len(prefix):]
        require(re.fullmatch(r"[A-Za-z0-9_.-]+",name) and name not in (".",".."),"Unsafe appcast asset name")
        require((folder/name).is_file() and not (folder/name).is_symlink(),f"Appcast asset missing: {name}")
        require(enclosure.get("length")==str((folder/name).stat().st_size),f"Invalid enclosure length: {name}")
        try: signature=base64.b64decode(enclosure.get(NS+"edSignature",""),validate=True)
        except ValueError:signature=b""
        require(len(signature)==64,f"Invalid enclosure signature: {name}")
        if enclosure is main:
            require(name==f"Error-{version}-update.zip","Incorrect primary update archive")
        else:
            require(name.endswith(".delta") and (enclosure.get(NS+"deltaFrom") or "").isdigit(),"Invalid delta enclosure")
            require(int(enclosure.get(NS+"deltaFrom"))<int(build),"Invalid delta source build")
        names.append(name)
    require(len(names)==len(set(names)),"Duplicate appcast asset")
    require(item.find(NS+"releaseNotesLink") is None,"Release notes must be embedded in the signed feed")
    return [feed.name,*names]

def finalize(args):
    work=args.work
    stage=work/"archives"
    stage.mkdir()
    name=f"Error-{args.version}-update.zip"
    # Copy only the already-stapled app into its update archive. No DMG or source.
    call("ditto","-c","-k","--keepParent",args.app,stage/name)
    # Delta generation needs the exact previous published ZIP, never rebuilt sources.
    prevdir=work/"previous"
    if prevdir.exists():
        for old in prevdir.glob("Error-*-update.zip"):shutil.copy2(old,stage/old.name)
    notes=args.notes.read_text()
    (stage/Path(name).with_suffix(".html")).write_text("<html><body><pre>"+html.escape(notes)+"</pre></body></html>")
    tools=Path((work/"tools-path.txt").read_text())
    prefix=f"https://github.com/{REPO}/releases/download/v{args.version}/"
    call(tools/"generate_appcast","--account",ACCOUNT,"--maximum-versions","1",
         "--maximum-deltas","1" if prevdir.exists() else "0","--embed-release-notes",
         "--download-url-prefix",prefix,"-o",stage/"appcast.xml",stage)
    # Sparkle automatically signs the feed when SURequireSignedFeed is enabled.
    # Verify it cryptographically using the same Keychain identity before publication.
    call(tools/"sign_update","--account",ACCOUNT,"--verify",stage/"appcast.xml")
    names=enclosure_assets(stage,args.version,args.build)
    info={"format":1,"version":args.version,"build":int(args.build),"bundle_id":ACCOUNT,
          "sparkle_version":SPARKLE_VERSION,"feed_url":FEED,
          "public_key":public_key((work/"public-key.txt").read_text()),
          "assets":{n:digest(stage/n) for n in names}}
    for n in names:
        require(not (args.output/n).exists(),f"Refusing to replace staged asset {n}")
        shutil.copy2(stage/n,args.output/n)
    (args.output/"sparkle-info.json").write_text(json.dumps(info,indent=2,sort_keys=True)+"\n")
    print("Sparkle release: "+", ".join(names),flush=True)

def validate(args):
    info=json.loads((args.output/"sparkle-info.json").read_text())
    require(info.get("format")==1 and info.get("version")==args.version and info.get("build")==int(args.build) and info.get("bundle_id")==ACCOUNT and info.get("feed_url")==FEED,
            "Sparkle release metadata mismatch")
    public_key(info.get("public_key"))
    names=enclosure_assets(args.output,args.version,args.build)
    require(set(info.get("assets",{}))==set(names),"Sparkle asset list mismatch")
    for name in names:
        require(digest(args.output/name)==info["assets"][name],f"Sparkle asset SHA-256 mismatch: {name}")
    print(json.dumps([*names,"sparkle-info.json"]))

def main():
    ap=argparse.ArgumentParser()
    sub=ap.add_subparsers(dest="action",required=True)
    p=sub.add_parser("prepare");p.add_argument("--work",type=Path,required=True);p.add_argument("--state",type=Path,required=True);p.add_argument("--previous-version",default="")
    p=sub.add_parser("plist");p.add_argument("--work",type=Path,required=True);p.add_argument("--plist",type=Path,required=True)
    p=sub.add_parser("finalize");p.add_argument("--work",type=Path,required=True);p.add_argument("--app",type=Path,required=True);p.add_argument("--notes",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True);p.add_argument("--version",required=True);p.add_argument("--build",required=True)
    p=sub.add_parser("validate");p.add_argument("--output",type=Path,required=True);p.add_argument("--version",required=True);p.add_argument("--build",required=True)
    args=ap.parse_args()
    {"prepare":prepare,"plist":configure_plist,"finalize":finalize,"validate":validate}[args.action](args)

if __name__=="__main__":
    try:main()
    except (RuntimeError,OSError,ValueError,subprocess.CalledProcessError,ET.ParseError) as e:
        print(f"Sparkle release error: {e}",file=sys.stderr)
        sys.exit(1)
