#!/usr/bin/env python3
"""Publish only the independently verified BD Explorer 1.3.7 stable release."""
import hashlib, io, json, os, pathlib, re, shutil, subprocess, sys, time, urllib.request, zipfile
import xml.etree.ElementTree as ET

REPO = "badung2/rustyfiles"
TAG = "bd-explorer-1.3.7"
PRODUCT = "1401a828a4454caabb8984ae1293c54da719694e"
TREE = "b65114737333682e7c6bf9c2c77cf64181a249c4"
SETUP = "BD-Explorer-1.3.7-x64-Setup.exe"
FULL = "bd-explorer-rf-1.3.7-full.nupkg"
FEED = "releases.win.json"
EXPECTED = {
    SETUP: (98505845, "ae028d98ceb18f9056b37ebd829b0ca72d5a08615ee86c897edd88ee9a75066f"),
    FULL: (90610293, "d5188188a131ee8de128c642b5c2a0e388903fed826c1e9e51b73e95d6970360"),
    FEED: (262, "6e1c4a78572d598f64aaf2ab9b3a30c630f20f67aa9a5dccfc6a23a49bec7c78"),
    "Argus-0.10.1-source.zip": (21907203, "22105a45d50f941a13a32714c697f8fabb17efc062c5ebd0d709ae69991239f2"),
    "Argus-LICENSE.txt": (34523, "0d96a4ff68ad6d4b6f1f30f713b18d5184912ba8dd389f86aa7710db079abcb0"),
    "Argus-THIRD-PARTY-NOTICES.txt": (349765, "4d63d1a9bb8da944badbfea5824f42319b5fd16c05a945f58665493620d6767f"),
    "BD-Explorer-LICENSE.txt": (1082, "38d886dd688e01bb99f248997323abeac0643f801de267d841d019d1b9741179"),
    "BD-Explorer-THIRD-PARTY-NOTICES.md": (5537, "adcda633245cd312cee4d44be22bf9b3053cb04ff6761e722f9b04510fdbd296"),
    "GPUI-LICENSE-APACHE.txt": (10768, "752daf2fb234ca4a1fa372c073fe127f44b7b90fd2529ae44273a64f9d53da7a"),
    "BD-Argus-integration-APACHE-2.0.txt": (10452, "3c0c18a18018f4e697cacd238e8fa973495b92b2600ceaff0fb2998028d69d14"),
    "BD-Argus-integration-NOTICE.txt": (1362, "374b3927fe0ca407a47bca78ecdc02a6f117f7e51b80d80be7afc7937ab9d322")
}
DIGEST_FILE = "SHA256SUMS.txt"

def need(ok, message):
    if not ok: raise RuntimeError(message)
def sha(path):
    with pathlib.Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()
def verify(path, expected):
    size, digest = expected
    need(path.is_file() and path.stat().st_size == size and sha(path) == digest, f"Wrong asset bytes: {path.name}")
def match_assets(release, expected):
    rows = release["assets"]
    need(len(rows) == len(expected) and {a["name"] for a in rows} == set(expected), "Draft/public asset whitelist mismatch.")
    for a in rows:
        name = a["name"]; size, digest = expected[name]
        need(a["size"] == size, "GitHub asset size mismatch: "+name)
        if a.get("digest"): need(a["digest"].lower() == "sha256:" + digest, "GitHub asset digest mismatch: "+name)

def public_json(url):
    with urllib.request.urlopen(urllib.request.Request(url,headers={"User-Agent":"BD-Explorer-release-verification","Accept":"application/vnd.github+json"}),timeout=60) as r:
        need(r.status==200,"Public API status not 200.")
        return json.load(r)
def public_file(url, destination, expected):
    for trial in range(4):
        try:
            need(url.startswith("https://github.com/"+REPO+"/releases/download/"+TAG+"/"),"Unexpected public asset URL")
            req=urllib.request.Request(url,headers={"User-Agent":"BD-Explorer-release-verification"})
            with urllib.request.urlopen(req,timeout=180) as r, destination.open("wb") as out:
                need(r.status==200,"Public asset HTTP status not 200.")
                shutil.copyfileobj(r,out)
            verify(destination,expected)
            return
        except Exception:
            if trial==3: raise
            time.sleep(4*(trial+1))

def main():
    need(os.environ.get("GITHUB_REPOSITORY")==REPO and os.environ.get("GITHUB_REF")=="refs/heads/bd-release-1.3.7-publish-20270102","Wrong verification context")
    need(subprocess.check_output(["git","rev-parse","HEAD^1"],text=True).strip()==PRODUCT,"Wrong product commit")
    expected=EXPECTED | {DIGEST_FILE:(1031,"97d90d5091c00a523fe9b73a834b2cb0cc58b57673ae5420057509b85fd7d0fb")}
    tag=public_json("https://api.github.com/repos/"+REPO+"/git/ref/tags/"+TAG)
    need(tag["object"]["type"]=="commit" and tag["object"]["sha"]==PRODUCT,"Public source tag changed")
    for attempt in range(8):
        try:
            public=public_json("https://api.github.com/repos/"+REPO+"/releases/latest")
            need(public["id"]==506665604 and public["tag_name"]==TAG and not public["draft"] and not public["prerelease"],"Latest stable state mismatch")
            match_assets(public,expected)
            release_list=public_json("https://api.github.com/repos/"+REPO+"/releases?per_page=10&page=1")
            stable=sorted([r for r in release_list if not r["draft"] and not r["prerelease"]],key=lambda r:r.get("published_at") or "",reverse=True)
            need(stable and stable[0]["id"]==506665604,"Updater stable release selection mismatch")
            feeds=[a for release in stable for a in release["assets"] if a["name"].lower()=="releases.win.json"]
            need(len(feeds)==1 and feeds[0]["browser_download_url"]==next(a for a in public["assets"] if a["name"]==FEED)["browser_download_url"],"Updater feed ambiguity")
            break
        except Exception:
            if attempt==7: raise
            time.sleep(5)
    downloads=pathlib.Path("public-byte-check");downloads.mkdir()
    for asset in public["assets"]:
        name=asset["name"]
        public_file(asset["browser_download_url"],downloads/name,expected[name])
        print("anonymous HTTP 200 and SHA-256 PASS",name,expected[name][0],flush=True)
    feed=json.loads((downloads/FEED).read_text())["Assets"]
    need(len(feed)==1,"Unexpected feed asset count")
    f=feed[0]
    need(f["PackageId"]=="bd-explorer-rf" and f["Version"]=="1.3.7" and f["Type"].lower()=="full" and f["FileName"]==FULL and f["Size"]==EXPECTED[FULL][0] and f["SHA256"].lower()==EXPECTED[FULL][1],"Public stable feed is not valid for 1.3.6")
    print("PUBLIC_RELEASE_VERIFIED=true",flush=True)
    print("PUBLIC_RELEASE_URL="+public["html_url"],flush=True)
    print("PUBLIC_UPDATER_FEED="+feeds[0]["browser_download_url"],flush=True)

if __name__=="__main__":
    main()
