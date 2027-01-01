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
ZIP_MEMBERS = {
    "Argus-0.10.1-source.zip":"lib/app/argus/Argus-0.10.1-source.zip",
    "Argus-LICENSE.txt":"lib/app/argus/LICENSE.txt",
    "Argus-THIRD-PARTY-NOTICES.txt":"lib/app/argus/THIRD-PARTY-NOTICES.txt",
    "BD-Explorer-LICENSE.txt":"lib/app/LICENSE",
    "BD-Explorer-THIRD-PARTY-NOTICES.md":"lib/app/THIRD-PARTY-NOTICES.md",
    "GPUI-LICENSE-APACHE.txt":"lib/app/GPUI-LICENSE-APACHE.txt",
    "BD-Argus-integration-APACHE-2.0.txt":"lib/app/BD-Argus-integration-APACHE-2.0.txt",
    "BD-Argus-integration-NOTICE.txt":"lib/app/BD-Argus-integration-NOTICE.txt"
}
STAGE = pathlib.Path("approved-release-assets")
DIGEST_FILE = "SHA256SUMS.txt"

def need(ok, message):
    if not ok: raise RuntimeError(message)
def sha(path):
    with pathlib.Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()
def verify(path, expected):
    size, digest = expected
    need(path.is_file() and path.stat().st_size == size and sha(path) == digest, f"Wrong asset bytes: {path.name}")
def gh(*args, json_result=False):
    p = subprocess.run(["gh", *args], check=True, text=True, capture_output=True)
    return json.loads(p.stdout) if json_result else p.stdout.strip()
def git_ref_absent(path):
    p = subprocess.run(["gh", "api", path], text=True, capture_output=True)
    need(p.returncode != 0 and re.search(r"HTTP 404\b",p.stderr), "Existing release/ref or unknown API error; refuse replacement")
def get_release():
    return gh("release", "view", TAG, "--repo", REPO, "--json", "tagName,isDraft,isPrerelease,targetCommitish,url,assets", json_result=True)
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
    need(os.environ.get("GITHUB_REPOSITORY")==REPO and os.environ.get("GITHUB_REF")=="refs/heads/bd-release-1.3.7-publish-20270102","Wrong publishing context")
    need(subprocess.check_output(["git","rev-parse","HEAD^1"],text=True).strip()==PRODUCT,"Wrong product commit")
    need(subprocess.check_output(["git","rev-parse","HEAD^1^{tree}"],text=True).strip()==TREE,"Wrong product tree")
    # These GitHub Actions artifacts are from final verified run only.
    proof=json.loads(pathlib.Path("setup-input/build-proof.json").read_text(encoding="utf-8-sig"))
    need(proof["source_commit"]==PRODUCT and proof["source_tree"]==TREE and proof["setup_verified"],"Setup proof is not the approved verified build")
    need(proof["uia"]["keyboard_query_uia"] and proof["uia"]["keyboard_focus_guest"] and proof["uia"]["close_main_stops_guest"],"Native verification missing")
    need(proof["native_update_version"]=="1.3.7" and proof["shell_defaults_unchanged"],"Upgrade verification missing")
    STAGE.mkdir()
    for name, location in [(SETUP,"setup-input"),(FULL,"feed-input"),(FEED,"feed-input")]:
        path=pathlib.Path(location)/name
        verify(path,EXPECTED[name])
        shutil.copyfile(path,STAGE/name)
    need((STAGE/SETUP).open("rb").read(2)==b"MZ","Invalid setup executable")
    manifest=json.loads((STAGE/FEED).read_text())
    need(len(manifest["Assets"])==1,"Expected exactly one stable full package.")
    f=manifest["Assets"][0]
    need(f["PackageId"]=="bd-explorer-rf" and f["Version"]=="1.3.7" and f["Type"].lower()=="full" and f["FileName"]==FULL and f["SHA256"].lower()==EXPECTED[FULL][1] and f["Size"]==EXPECTED[FULL][0],"Update feed mismatch")
    with zipfile.ZipFile(STAGE/FULL) as z:
        root=ET.fromstring(z.read("bd-explorer-rf.nuspec"))
        meta={e.tag.rsplit("}",1)[-1]:e.text for e in list(root)[0]}
        need(all(meta.get(k)==v for k,v in {"id":"bd-explorer-rf","version":"1.3.7","channel":"win","mainExe":"bd-explorer-rf.exe","rid":"win-x64","shortcutAumid":"velopack.bd-explorer-rf"}.items()),"Nupkg manifest mismatch")
        need(hashlib.sha256(z.read("lib/app/argus/Argus.exe")).hexdigest()=="de93af6da2e665658802e30a5440fbed728749e2967a7cab343a5ddc222990c5","Argus binary mismatch")
        for name, member in ZIP_MEMBERS.items():
            (STAGE/name).write_bytes(z.read(member))
            verify(STAGE/name,EXPECTED[name])
        with zipfile.ZipFile(STAGE/"Argus-0.10.1-source.zip") as source:
            names=source.namelist()
            need(len(names)==3178 and "Argus-0.10.1/BD-EXPLORER-MODIFICATIONS.md" in names and "Argus-0.10.1/LICENSE" in names and "Argus-0.10.1/Cargo.lock" in names,"Corresponding source contents mismatch")
            for name in names:
                parts=pathlib.PurePosixPath(name).parts
                need(name.startswith("Argus-0.10.1/") and ".." not in parts and ".git" not in parts and not re.search(r"(?:^|/)(?:\.env(?:\..*)?|runneradmin|bd-explorer-ci-fixture)(?:/|$)",name,re.I),"Unexpected private/unsafe path in corresponding source")
    sums="".join(f"{digest}  {name}\n" for name,(_,digest) in sorted(EXPECTED.items()))
    (STAGE/DIGEST_FILE).write_text(sums,encoding="utf-8")
    expected=EXPECTED|{DIGEST_FILE:((STAGE/DIGEST_FILE).stat().st_size,sha(STAGE/DIGEST_FILE))}
    need({p.name for p in STAGE.iterdir()}==set(expected),"Release includes unapproved file")
    for name, requirement in expected.items():verify(STAGE/name,requirement)
    print("Validated approved release assets:",len(expected),flush=True)
    for name,(length,digest) in sorted(expected.items()):print(f"{length} {digest} {name}",flush=True)
    git_ref_absent("repos/"+REPO+"/git/ref/tags/"+TAG)
    git_ref_absent("repos/"+REPO+"/releases/tags/"+TAG)
    existing=gh("api","repos/"+REPO+"/releases?per_page=100",json_result=True)
    need(not any(r.get("tag_name")==TAG for r in existing),"Tag already attached to a release")
    notes=pathlib.Path("release-notes-approved.md")
    notes.write_text("""## BD Explorer / BD 탐색기 1.3.7

Windows x64 설치 및 안정 업데이트용 공식 포크 릴리즈입니다.

- 작업 관리자를 휴지통 아래 탐색 창에서 열고, 기존 파일 탭을 유지합니다.
- Argus의 라이트·다크 모드 가독성과 키보드 검색을 수정했습니다.
- 작업 관리자 창은 하나만 실행되며, 다른 탐색 창에서도 재사용됩니다.
- 기존 설치의 설정, 즐겨찾기 및 검색 색인을 유지하는 업데이트를 지원합니다.

신규 사용자는 **BD-Explorer-1.3.7-x64-Setup.exe**를 사용하세요.
기존 1.3.6 사용자는 설정의 업데이트 화면에서 확인, 다운로드, 재시작을 선택할 수 있습니다.
설치파일은 코드 서명되지 않았으며, SHA-256은 SHA256SUMS.txt에서 확인할 수 있습니다.

BD Explorer is a modified fork of RustyFiles (MIT). The separately executing modified Argus v0.10.1 component is AGPL-3.0-or-later. Exact corresponding Argus source and the original licenses/notices accompany both installed packages and this release. The release's Git tag points to the exact BD Explorer source used to build these assets. No portable edition is included.

Source: https://github.com/badung2/rustyfiles/tree/1401a828a4454caabb8984ae1293c54da719694e
""",encoding="utf-8")
    # Create a draft, then verify each uploaded byte before publishing. Never overwrite anything.
    print("Creating draft release "+TAG,flush=True)
    gh("release","create",TAG,"--repo",REPO,"--draft","--target",PRODUCT,"--title","BD Explorer / BD 탐색기 1.3.7","--notes-file",str(notes))
    draft=get_release()
    need(draft["tagName"]==TAG and draft["isDraft"] and not draft["isPrerelease"] and draft["targetCommitish"]==PRODUCT and not draft["assets"],"Unexpected draft identity")
    gh("release","upload",TAG,*[str(STAGE/name) for name in sorted(expected)],"--repo",REPO)
    draft=get_release()
    need(draft["isDraft"] and not draft["isPrerelease"] and draft["targetCommitish"]==PRODUCT,"Draft identity changed")
    match_assets(draft,expected)
    verify_dir=pathlib.Path("draft-byte-check");verify_dir.mkdir()
    gh("release","download",TAG,"--repo",REPO,"--dir",str(verify_dir),"--pattern","*")
    need({p.name for p in verify_dir.iterdir()}==set(expected),"Draft downloadable asset set mismatch")
    for name,requirement in expected.items():verify(verify_dir/name,requirement)
    print("Draft asset whitelist and SHA-256 verified by authenticated round-trip download; publishing approved stable release.",flush=True)
    gh("release","edit",TAG,"--repo",REPO,"--draft=false","--prerelease=false","--latest")
    published=get_release()
    need(not published["isDraft"] and not published["isPrerelease"] and published["tagName"]==TAG,"Publication state mismatch")
    match_assets(published,expected)
    tag_commit=gh("api","repos/"+REPO+"/commits/"+TAG,"--jq",".sha")
    need(tag_commit==PRODUCT,"Published tag does not resolve to verified product source")
    public=None
    for trial in range(8):
        try:
            public=public_json("https://api.github.com/repos/"+REPO+"/releases/latest")
            need(public["tag_name"]==TAG and not public["draft"] and not public["prerelease"],"Latest public release mismatch")
            break
        except Exception:
            if trial==7:raise
            time.sleep(5)
    match_assets(public,expected)
    pub_releases=public_json("https://api.github.com/repos/"+REPO+"/releases?per_page=10&page=1")
    stable=sorted([r for r in pub_releases if not r["draft"] and not r["prerelease"]],key=lambda r:r.get("published_at") or "",reverse=True)
    need(stable and stable[0]["tag_name"]==TAG,"Updater stable release selection mismatch")
    feeds=[a for release in stable for a in release["assets"] if a["name"].lower()=="releases.win.json"]
    need(len(feeds)==1 and feeds[0]["browser_download_url"]==next(a for a in public["assets"] if a["name"]==FEED)["browser_download_url"],"Updater stable feed ambiguity")
    downloads=pathlib.Path("public-byte-check");downloads.mkdir()
    for asset in public["assets"]:
        name=asset["name"]
        public_file(asset["browser_download_url"],downloads/name,expected[name])
    need(json.loads((downloads/FEED).read_text())["Assets"][0]["Version"]=="1.3.7","Public feed version mismatch")
    print("Public stable release, exact tag, updater feed, and all anonymous download bytes VERIFIED",flush=True)
    print("RELEASE_URL="+public["html_url"],flush=True)
    print("SETUP_URL="+next(a["browser_download_url"] for a in public["assets"] if a["name"]==SETUP),flush=True)
    print("PUBLIC_ASSET_COUNT="+str(len(expected)),flush=True)
    print("PUBLIC_SHA256SUMS="+expected[DIGEST_FILE][1],flush=True)

if __name__=="__main__":
    main()
