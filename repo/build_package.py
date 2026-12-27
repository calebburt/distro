#!/usr/bin/env python3
import os
import shlex
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent
DISTRO = REPO.parent
RECIPES = REPO / "recipes"
BUILD = REPO / "build"
OUT = REPO / "out"
TOOL = REPO / "tool"


def log(msg):
    print(f"==> {msg}", flush=True)


def die(msg):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def run(cmd, **kw):
    print("+", " ".join(shlex.quote(str(c)) for c in cmd), flush=True)
    subprocess.run(cmd, check=True, **kw)


def load_recipe(path):
    meta = {"NAME": path.name, "DESC": "", "DEPS": "", "VERSION": ""}
    env_path = path / "recipe.env"
    if not env_path.is_file():
        die(f"missing {env_path}")
    for line in env_path.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.strip().strip('"').strip("'")
        if k:
            meta[k] = v
    meta["NAME"] = meta.get("NAME") or path.name
    meta["DEPS"] = [d for d in meta.get("DEPS", "").replace(",", " ").split() if d]
    meta["_dir"] = path
    return meta


def discover():
    if not RECIPES.is_dir():
        return []
    return [load_recipe(p) for p in sorted(RECIPES.iterdir()) if p.is_dir()]


def topo_sort(recipes, wanted=None):
    by_name = {r["NAME"]: r for r in recipes}
    if wanted:
        missing = [n for n in wanted if n not in by_name]
        if missing:
            die("unknown recipe(s): " + ", ".join(missing))
        # include dependencies of wanted
        order = []
        seen = set()
        def add(name, stack):
            if name in seen:
                return
            if name in stack:
                die("dependency cycle: " + " -> ".join(stack + [name]))
            r = by_name.get(name)
            if not r:
                die(f"missing dependency recipe: {name}")
            for d in r["DEPS"]:
                add(d, stack + [name])
            seen.add(name)
            order.append(r)
        for n in wanted:
            add(n, [])
        return order
    # full order
    order = []
    seen = set()
    temp = set()
    def visit(name, stack):
        if name in seen:
            return
        if name in temp:
            die("dependency cycle: " + " -> ".join(stack + [name]))
        r = by_name.get(name)
        if not r:
            die(f"missing dependency recipe: {name}")
        temp.add(name)
        for d in r["DEPS"]:
            visit(d, stack + [name])
        temp.remove(name)
        seen.add(name)
        order.append(r)
    for r in recipes:
        visit(r["NAME"], [])
    return order


def default_env(host=False):
    target = os.environ.get("TARGET") or os.environ.get("TARGET_ARCH") or "aarch64-linux-gnu"
    sysroot = Path(os.environ.get("SYSROOT", DISTRO / "sysroots" / target))
    toolchain = Path(os.environ.get("TOOLCHAIN", DISTRO / "toolchains" / target))
    cross_cc = os.environ.get("CROSS_CC") or str(toolchain / "bin" / f"{target}-gcc")
    if not Path(cross_cc).exists():
        alt = toolchain / "bin" / "gcc"
        if alt.exists():
            cross_cc = str(alt)
    host_cc = os.environ.get("HOST_CC") or os.environ.get("CC_FOR_BUILD") or "cc"
    if host:
        return {
            "TARGET": "host",
            "DISTRO_ROOT": str(DISTRO),
            "SYSROOT": str(sysroot),
            "TOOLCHAIN": str(toolchain),
            "CROSS_CC": "",
            "HOST_CC": host_cc,
            "BUILD_FOR": "host",
        }
    return {
        "TARGET": target,
        "DISTRO_ROOT": str(DISTRO),
        "SYSROOT": str(sysroot),
        "TOOLCHAIN": str(toolchain),
        "CROSS_CC": cross_cc,
        "HOST_CC": host_cc,
        "BUILD_FOR": "target",
    }


def out_dir_for(env):
    if env.get("BUILD_FOR") == "host":
        return OUT / "host"
    return OUT / env["TARGET"]


def build_dir_for(env):
    if env.get("BUILD_FOR") == "host":
        return BUILD / "host"
    return BUILD / env["TARGET"]


def stamp_path(name, env):
    return build_dir_for(env) / name / ".stamp"


def needs_build(r, env, force):
    stamp = stamp_path(r["NAME"], env)
    if force or not stamp.exists():
        return True
    stamp_m = stamp.stat().st_mtime
    recipe_dir = r["_dir"]
    for p in recipe_dir.rglob("*"):
        if p.is_file() and p.stat().st_mtime > stamp_m:
            return True
    # rebuild if builder/tool changed
    for t in [TOOL / "pkgbuild", Path(__file__)]:
        if t.exists() and t.stat().st_mtime > stamp_m:
            return True
    return False


def build_one(r, env, force):
    name = r["NAME"]
    if not needs_build(r, env, force):
        log(f"{name} ({env.get('BUILD_FOR','target')}): up to date")
        return
    recipe_dir = r["_dir"]
    bdir = build_dir_for(env) / name
    stage = bdir / "root"
    script = recipe_dir / "stage.sh"
    if not script.is_file():
        die(f"missing {script}")

    if stage.exists():
        subprocess.run(["rm", "-rf", str(stage)], check=True)
    stage.mkdir(parents=True, exist_ok=True)
    out = out_dir_for(env)
    out.mkdir(parents=True, exist_ok=True)

    log(f"staging {name} for {env.get('BUILD_FOR','target')}")
    cmd_env = os.environ.copy()
    cmd_env.update(env)
    cmd_env.update({
        "NAME": name,
        "DESC": r.get("DESC", ""),
        "VERSION": r.get("VERSION", ""),
        "STAGE": str(stage),
        "OUT_DIR": str(out),
    })
    run(["bash", str(script), str(stage), env["DISTRO_ROOT"], env["SYSROOT"], env["TARGET"], env["CROSS_CC"]],
        env=cmd_env, cwd=str(recipe_dir))

    pkgbuild = TOOL / "pkgbuild"
    if not pkgbuild.exists():
        die(f"missing {pkgbuild} (run: make -C repo tools)")

    cmd = [str(pkgbuild), "dir", str(stage), "--name", name, "--out-dir", str(out), "--index", str(out / "packages.json")]
    desc = r.get("DESC", "")
    if desc:
        cmd += ["--desc", desc]
    for dep in r["DEPS"]:
        cmd += ["--dep", dep]
    log(f"packaging {name}")
    run(cmd, env=cmd_env)

    stamp = stamp_path(name, env)
    stamp.parent.mkdir(parents=True, exist_ok=True)
    stamp.write_text("ok\n")
    log(f"built {name} ({env.get('BUILD_FOR','target')})")


def cmd_list():
    recipes = discover()
    if not recipes:
        print("(no recipes)")
        return
    for r in topo_sort(recipes):
        deps = (" deps=" + ",".join(r["DEPS"])) if r["DEPS"] else ""
        print(f"{r['NAME']}{deps} - {r.get('DESC','')}")


def cmd_build(args):
    force = False
    host = False
    names = []
    for a in args:
        if a in ("-f", "--force"):
            force = True
        elif a == "--host":
            host = True
        else:
            names.append(a)
    recipes = discover()
    if not recipes:
        die("no recipes found in repo/recipes")
    env = default_env(host=host)
    selected = topo_sort(recipes, names or None)
    # sanity: cross compiler required for target builds unless explicitly host
    if env.get("BUILD_FOR") != "host":
        if not Path(env["CROSS_CC"]).exists():
            die(f"cross compiler not found: {env['CROSS_CC']} (set CROSS_CC or build toolchain)")
    for r in selected:
        build_one(r, env, force)
    log(f"done ({len(selected)} package(s)) -> {out_dir_for(env)}")


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        print("Usage: build_package.py <list|build> [--force] [--host] [name...]")
        return 0
    cmd = sys.argv[1]
    args = sys.argv[2:]
    if cmd == "list":
        cmd_list()
    elif cmd == "build":
        cmd_build(args)
    else:
        die(f"unknown command: {cmd}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
