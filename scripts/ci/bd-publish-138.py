#!/usr/bin/env python3
"""Publish only the independently verified BD Explorer 1.3.8 stable update (no installer)."""
import hashlib, io, json, os, pathlib, re, shutil, subprocess, sys, time, urllib.request, zipfile
import xml.etree.ElementTree as ET

REPO = "badung2/rustyfiles"
TAG = "bd-explorer-1.3.8"
PRODUCT = "f7d175255cae0f09441adb6d70c3d4158d48543f"
TREE = "9d20cd56d72648d78afa5f2f3261ab6f8c6b3410"
FULL = "bd-explorer-rf-1.3.8-full.nupkg"
FEED = "releases.win.json"
EXPECTED = {
    "Argus-0.10.1-source.zip": [
        21908244,
        "a8ef1e8c1027878329790f4f89d4d786a43e7850b2da75f66f29b0a6325f652c"
    ],
    "Argus-LICENSE.txt": [
        34523,
        "0d96a4ff68ad6d4b6f1f30f713b18d5184912ba8dd389f86aa7710db079abcb0"
    ],
    "Argus-THIRD-PARTY-NOTICES.txt": [
        349765,
        "4d63d1a9bb8da944badbfea5824f42319b5fd16c05a945f58665493620d6767f"
    ],
    "BD-Argus-integration-APACHE-2.0.txt": [
        10452,
        "3c0c18a18018f4e697cacd238e8fa973495b92b2600ceaff0fb2998028d69d14"
    ],
    "BD-Argus-integration-NOTICE.txt": [
        1362,
        "374b3927fe0ca407a47bca78ecdc02a6f117f7e51b80d80be7afc7937ab9d322"
    ],
    "BD-Explorer-LICENSE.txt": [
        1082,
        "38d886dd688e01bb99f248997323abeac0643f801de267d841d019d1b9741179"
    ],
    "BD-Explorer-THIRD-PARTY-NOTICES.md": [
        5537,
        "adcda633245cd312cee4d44be22bf9b3053cb04ff6761e722f9b04510fdbd296"
    ],
    "GPUI-LICENSE-APACHE.txt": [
        10768,
        "752daf2fb234ca4a1fa372c073fe127f44b7b90fd2529ae44273a64f9d53da7a"
    ],
    "bd-explorer-rf-1.3.8-full.nupkg": [
        89680817,
        "199241b053a44d1327d9f2e6ce02e57ff34825b607726278fc8470b67e0544d2"
    ],
    "releases.win.json": [
        262,
        "ba616b0ace976c6e278d2a73893ba3196f9ca3282c7861c90d77b8ab3dcd8f25"
    ]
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
    need(os.environ.get("GITHUB_REPOSITORY")==REPO and os.environ.get("GITHUB_REF")=="refs/heads/bd-release-1.3.8-publish-20270102","Wrong publishing context")
    need(subprocess.check_output(["git","rev-parse","HEAD^1"],text=True).strip()==PRODUCT,"Wrong product commit")
    need(subprocess.check_output(["git","rev-parse","HEAD^1^{tree}"],text=True).strip()==TREE,"Wrong product tree")
    # Final exact verified candidate only; proof is never released.
    proof=json.loads(pathlib.Path("update-input/build-proof.json").read_text(encoding="utf-8-sig"))
    need(proof["source_commit"]==PRODUCT and proof["source_tree"]==TREE and proof["update_only_verified"],"Wrong exact update proof")
    need(not proof["setup_generated"] and proof["temporary_portable_removed"] and not proof["portable_deliverable"] and proof["native_update_version"]=="1.3.8" and proof["old_installed_version"].startswith("1.3.7") and proof["shell_defaults_unchanged"] and proof["saved_index_preserved_on_apply"] and proof["old_splash_present_new_absent"],"Upgrade/no-installer proof missing")
    for gate in ["task_sidebar_only","sidebar_below_recycle","one_guest","popup_owned_correctly","legible_light","keyboard_focus_guest","keyboard_query_uia","keyboard_query_screenshot","explorer_plus_no_task_tab","parked_after_plus","same_guest_after_return","second_close","reuse_after_close","close_main_stops_guest","dark_tested","dark_close","light_theme_match","dark_theme_match","same_guest_after_inactive","drive_tree_pass","drive_return_same_guest","tray_hidden_while_open","resident_after_close","tray_hidden_while_resident"]:
        need(proof["uia"][gate], "Missing GUI gate: "+gate)
    need({f.name for f in pathlib.Path("update-input").iterdir()}=={FULL,FEED,"build-proof.json"},"Unapproved final input artifact member")
    STAGE.mkdir()
    for name in [FULL, FEED]:
        path=pathlib.Path("update-input")/name
        verify(path,EXPECTED[name])
        shutil.copyfile(path,STAGE/name)
    manifest=json.loads((STAGE/FEED).read_text())
    need(len(manifest["Assets"])==1,"Expected exactly one stable full package.")
    f=manifest["Assets"][0]
    need(f["PackageId"]=="bd-explorer-rf" and f["Version"]=="1.3.8" and f["Type"].lower()=="full" and f["FileName"]==FULL and f["SHA256"].lower()==EXPECTED[FULL][1] and f["Size"]==EXPECTED[FULL][0],"Update feed mismatch")
    with zipfile.ZipFile(STAGE/FULL) as z:
        need(not any(re.search(r"splashimage|splash\.(?:webp|gif)$",n,re.I) for n in z.namelist()),"Old splash file in update package")
        need(hashlib.sha256(z.read("lib/app/BD Explorer_ExecutionStub.exe")).hexdigest()=="cc127ea2bb250bc5850b406af55ab55acace74158de8a22041207bf5b6ba918c","Verified launcher mismatch")
        root=ET.fromstring(z.read("bd-explorer-rf.nuspec"))
        meta={e.tag.rsplit("}",1)[-1]:e.text for e in list(root)[0]}
        need(all(meta.get(k)==v for k,v in {"id":"bd-explorer-rf","version":"1.3.8","channel":"win","mainExe":"bd-explorer-rf.exe","rid":"win-x64","shortcutAumid":"velopack.bd-explorer-rf"}.items()),"Nupkg manifest mismatch")
        need(hashlib.sha256(z.read("lib/app/argus/Argus.exe")).hexdigest()=="acfcf571e1da961195899e1816795ba0d4982ff597c4c70c19d18fb6de042ad3","Argus binary mismatch")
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
    prior=next((r for r in existing if r.get("tag_name")=="bd-explorer-1.3.7"),None)
    need(prior is not None and prior["id"]==506665604 and not prior["draft"] and not prior["prerelease"] and len(prior["assets"])==12, "Previously approved release changed")
    need(any(a["name"]=="BD-Explorer-1.3.7-x64-Setup.exe" and a["size"]==98505845 and a.get("digest") in [None,"sha256:ae028d98ceb18f9056b37ebd829b0ca72d5a08615ee86c897edd88ee9a75066f"] for a in prior["assets"]),"Prior installer no longer matches")
    prior_identity=(prior["id"],prior["tag_name"],prior["target_commitish"],prior["published_at"],sorted((a["id"],a["name"],a["size"],a.get("digest")) for a in prior["assets"]))
    notes=pathlib.Path("release-notes-approved.md")
    notes.write_text("""## BD Explorer / BD 탐색기 1.3.8

Windows x64 기존 설치용 안정 업데이트입니다. 새 설치파일은 이 버전에서 제공하지 않습니다.

- 드라이브 탐색 창에서 하위 폴더를 트리로 펼칠 수 있도록 개선했습니다.
- 트레이 아이콘 숨기기와 백그라운드 실행 동작을 수정했습니다.
- 내장 작업 관리자의 배경색이 탐색기 테마와 활성화 상태를 따르도록 개선했습니다.
- 이전 RustyFiles 업데이트 애니메이션 대신 기본 업데이트 진행 표시를 사용하도록 수정했습니다. 1.3.7에서 이번 버전으로 업데이트할 때는 이전 애니메이션이 한 번 더 표시될 수 있습니다.

기존 설치는 설정의 업데이트 메뉴에서 확인, 다운로드, 재시작을 선택하세요.
신규 설치는 [1.3.7 설치파일](https://github.com/badung2/rustyfiles/releases/download/bd-explorer-1.3.7/BD-Explorer-1.3.7-x64-Setup.exe)을 설치한 후 앱에서 업데이트할 수 있습니다.
SHA-256은 SHA256SUMS.txt에서 확인할 수 있습니다.

BD Explorer is a modified fork of RustyFiles (MIT). The separately executing modified Argus v0.10.1 component is AGPL-3.0-or-later. Exact corresponding Argus source and the original licenses/notices accompany both installed packages and this release. The release's Git tag points to the exact BD Explorer source used to build these assets. No new installer or portable edition is included.

Source: https://github.com/badung2/rustyfiles/tree/f7d175255cae0f09441adb6d70c3d4158d48543f
""",encoding="utf-8")
    # Create a draft, then verify each uploaded byte before publishing. Never overwrite anything.
    print("Creating draft release "+TAG,flush=True)
    gh("release","create",TAG,"--repo",REPO,"--draft","--target",PRODUCT,"--title","BD Explorer / BD 탐색기 1.3.8","--notes-file",str(notes))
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
    downloads=pathlib.Path("public-byte-check");downloads.mkdir()
    for asset in public["assets"]:
        name=asset["name"]
        public_file(asset["browser_download_url"],downloads/name,expected[name])
    need(json.loads((downloads/FEED).read_text())["Assets"][0]["Version"]=="1.3.8","Public feed version mismatch")
    for trial in range(8):
        try:
            pub_releases=public_json("https://api.github.com/repos/"+REPO+"/releases?per_page=10&page=1")
            stable=sorted([r for r in pub_releases if not r["draft"] and not r["prerelease"]],key=lambda r:r.get("published_at") or "",reverse=True)
            need(stable and stable[0]["tag_name"]==TAG,"Updater stable release ordering mismatch")
            break
        except Exception:
            if trial==7:raise
            time.sleep(5)
    prior_after=next((r for r in stable if r.get("tag_name")=="bd-explorer-1.3.7"),None)
    need(prior_after is not None and (prior_after["id"],prior_after["tag_name"],prior_after["target_commitish"],prior_after["published_at"],sorted((a["id"],a["name"],a["size"],a.get("digest")) for a in prior_after["assets"]))==prior_identity,"Prior release state changed")
    # Pinned vendored GithubSource reads up to 10 stable releases, merges channel feeds, and
    # downloads a named package from the first release having the matching name.
    offered=[]
    for release in stable:
        for feed_asset in [a for a in release["assets"] if a["name"].lower()==FEED]:
            if release["tag_name"]==TAG:
                feed=json.loads((downloads/FEED).read_text())
            elif release["tag_name"]=="bd-explorer-1.3.7":
                old_feed=downloads/"prior-feed.json"
                url=feed_asset["browser_download_url"]
                need(url=="https://github.com/"+REPO+"/releases/download/bd-explorer-1.3.7/"+FEED,"Unexpected prior feed URL")
                with urllib.request.urlopen(urllib.request.Request(url,headers={"User-Agent":"BD-Explorer-release-verification"}),timeout=60) as r:
                    old_feed.write_bytes(r.read(4096))
                verify(old_feed,(262,"6e1c4a78572d598f64aaf2ab9b3a30c630f20f67aa9a5dccfc6a23a49bec7c78"))
                feed=json.loads(old_feed.read_text())
            else:
                raise RuntimeError("Unexpected other stable feed; manual inspection required")
            for a in feed["Assets"]:
                valid=(a["PackageId"]=="bd-explorer-rf" and a["Type"].lower()=="full" and re.fullmatch(r"\d+\.\d+\.\d+",a["Version"]) and a["FileName"]==f"bd-explorer-rf-{a['Version']}-full.nupkg" and a["Size"]>0 and re.fullmatch(r"[a-fA-F0-9]{64}",a["SHA256"]))
                if valid:offered.append((tuple(map(int,a["Version"].split("."))),a,release["tag_name"]))
    need(len(offered)==2 and {v for v,_,_ in offered}=={(1,3,7),(1,3,8)},"Unexpected combined stable feed")
    version,latest_asset,source_tag=max(offered,key=lambda row:row[0])
    need(version==(1,3,8) and source_tag==TAG and latest_asset["SHA256"].lower()==EXPECTED[FULL][1],"Newest valid stable update selection mismatch")
    matching=[r for r in stable if any(a["name"]==latest_asset["FileName"] for a in r["assets"])]
    need(len(matching)==1 and matching[0]["tag_name"]==TAG,"Full package name ambiguity")
    print("Public stable update, exact tag, combined updater feed, unchanged prior release and all anonymous download bytes VERIFIED",flush=True)
    print("RELEASE_URL="+public["html_url"],flush=True)
    print("UPDATE_URL="+next(a["browser_download_url"] for a in public["assets"] if a["name"]==FULL),flush=True)
    print("PUBLIC_ASSET_COUNT="+str(len(expected)),flush=True)
    print("PUBLIC_SHA256SUMS="+expected[DIGEST_FILE][1],flush=True)

if __name__=="__main__":
    main()
