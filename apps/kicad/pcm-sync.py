#!/usr/bin/env python3
"""Install every package of the team PCM repository into the browser KiCad, as KiCad's PCM would.

Runs as root in the init container `kicad-settings` on every pod start, so the browser KiCad always has
exactly the versions pinned at https://pcm.gedicke.dev (R-08 "same versions"). Packages land where the
PCM puts them and are recorded in installed_packages.json under our repository, so the PCM dialog shows
them as installed and offers updates. Packages from other repositories are left alone.
A network or repository error keeps what is installed; the pod still starts.

`python3 pcm-sync.py --selftest` checks the version and path logic offline.
"""
import hashlib, io, json, os, shutil, sys, time, urllib.request, zipfile

REPO_URL = "https://pcm.gedicke.dev/repository.json"
REPO_ID = hashlib.sha256(REPO_URL.encode()).hexdigest()[:16]  # how KiCad names a repository (pcm.cpp)
KICAD = (10, 0, 3)  # running KiCad version: keep in step with the image tag in kicad.yaml
THIRD = "/config/.local/share/kicad/10.0/3rdparty"
INSTALLED = "/config/.config/kicad/10.0/installed_packages.json"
DIRS = {"plugins", "footprints", "3dmodels", "symbols", "resources", "colors", "templates", "scripts"}
# The upstream zip carries a glibc router; the image is Alpine (musl), so use the router built in the image.
MUSL_ROUTER = {"com.github.drandyhaas.kicadroutingtools": "/opt/kicad-plugins/KiCadRoutingTools/rust_router"}


def get(url, sha=None):
    with urllib.request.urlopen(url, timeout=120) as r:
        data = r.read()
    if sha and hashlib.sha256(data).hexdigest() != sha:
        raise ValueError(f"sha256 mismatch: {url}")
    return data


def vtuple(s, fill):
    parts = [int(p) for p in str(s).split(".")[:3]]
    return tuple(parts + [fill] * (3 - len(parts)))


def pick(pkg):
    """Newest version compatible with this KiCad on Linux (same rules as pcm.cpp), or None."""
    ok = [v for v in pkg["versions"]
          if vtuple(v["kicad_version"], 0) <= KICAD
          and ("kicad_version_max" not in v or vtuple(v["kicad_version_max"], 999) >= KICAD)
          and (not v.get("platforms") or "linux" in v["platforms"])]
    return max(ok, key=lambda v: vtuple(v["version"], 0), default=None)


def target(name, clean_id):
    """<folder>/<rest> in the zip -> 3rdparty/<folder>/<clean_id>/<rest>; None to skip (pcm_task_manager.cpp)."""
    parts = name.split("/")
    if len(parts) < 2 or parts[0] not in DIRS or not parts[-1] or ".." in parts:
        return None
    return os.path.join(THIRD, parts[0], clean_id, *parts[1:])


def remove(ident):
    clean = ident.replace(".", "_")
    for d in DIRS:
        shutil.rmtree(os.path.join(THIRD, d, clean), ignore_errors=True)


def install(pkg, ver):
    ident = pkg["identifier"]
    clean = ident.replace(".", "_")
    data = get(ver["download_url"], ver["download_sha256"])
    remove(ident)
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        for info in z.infolist():
            dst = target(info.filename, clean)
            if dst is None or info.is_dir():
                continue
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with z.open(info) as src, open(dst, "wb") as out:
                shutil.copyfileobj(src, out)
            mode = info.external_attr >> 16
            if mode:
                os.chmod(dst, mode & 0o755 | 0o644)
    if ident in MUSL_ROUTER:
        src_dir = MUSL_ROUTER[ident]
        dst_dir = os.path.join(THIRD, "plugins", clean, "rust_router")
        os.makedirs(dst_dir, exist_ok=True)
        for f in os.listdir(src_dir):
            if f.startswith("grid_router") and f.endswith(".so"):
                shutil.copy2(os.path.join(src_dir, f), os.path.join(dst_dir, f))


def sync():
    repo = json.loads(get(REPO_URL))
    pkgs = json.loads(get(repo["packages"]["url"], repo["packages"]["sha256"]))["packages"]
    try:
        installed = json.load(open(INSTALLED))
    except (OSError, ValueError):
        installed = {"packages": []}
    ours = {e["package"]["identifier"]: e for e in installed["packages"] if e.get("repository_id") == REPO_ID}
    others = [e for e in installed["packages"] if e.get("repository_id") != REPO_ID]
    wanted = {}
    for pkg in pkgs:
        ver = pick(pkg)
        if ver is None:
            print(f"pcm-sync: skip {pkg['identifier']} (not compatible with KiCad {KICAD})")
            continue
        ident = pkg["identifier"]
        others = [e for e in others if e["package"]["identifier"] != ident]  # ours wins over a manual install
        old = ours.get(ident)
        present = any(os.path.isdir(os.path.join(THIRD, d, ident.replace(".", "_"))) for d in DIRS)
        if old and old["current_version"] == ver["version"] and present:
            wanted[ident] = old
            continue
        try:
            install(pkg, ver)
        except Exception as e:  # one broken package must not block the others or the pod
            print(f"pcm-sync: FAILED {ident} {ver['version']}: {e}")
            if old:
                wanted[ident] = old
            continue
        print(f"pcm-sync: installed {ident} {ver['version']}")
        wanted[ident] = {"package": pkg, "current_version": ver["version"], "repository_id": REPO_ID,
                         "repository_name": repo["name"], "install_timestamp": int(time.time()), "pinned": False}
    for ident in set(ours) - set(wanted):  # dropped from our repository: uninstall
        remove(ident)
        print(f"pcm-sync: removed {ident}")
    os.makedirs(os.path.dirname(INSTALLED), exist_ok=True)
    with open(INSTALLED, "w") as f:
        json.dump({"packages": others + list(wanted.values())}, f, indent=4)
    for root, dirs, files in os.walk("/config/.local/share/kicad"):
        for n in dirs + files:
            os.lchown(os.path.join(root, n), 1000, 1000)
    os.lchown(INSTALLED, 1000, 1000)


def selftest():
    v = lambda ver, mn, mx=None, pl=None: dict(version=ver, kicad_version=mn, **({"kicad_version_max": mx} if mx else {}),
                                               **({"platforms": pl} if pl else {}))
    assert pick({"versions": [v("1.0", "9.0"), v("2.0", "10.0"), v("3.0", "11.0")]})["version"] == "2.0"
    assert pick({"versions": [v("1.0", "6.0", "9.99")]}) is None
    assert pick({"versions": [v("1.0", "7.0", "10.99")]})["version"] == "1.0"
    assert pick({"versions": [v("1.0", "8.0", pl=["windows", "macos"])]}) is None
    assert pick({"versions": [v("1.10", "8.0"), v("1.9", "8.0")]})["version"] == "1.10"
    assert target("plugins/a/b.py", "x_y") == os.path.join(THIRD, "plugins", "x_y", "a", "b.py")
    assert target("metadata.json", "x") is None and target("plugins/", "x") is None
    assert target("plugins/../../etc/passwd", "x") is None and target("evil/a", "x") is None
    assert REPO_ID == "133e60e02ccb6e88"
    print("selftest ok")


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        selftest()
    else:
        try:
            sync()
        except Exception as e:
            print(f"pcm-sync: repository unavailable, keeping installed packages: {e}")
