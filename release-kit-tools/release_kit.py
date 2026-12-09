#!/usr/bin/env python3
"""Build an app's release kit from an XcodeGen project.

    release_kit.py [project-dir]        (reads <project-dir>/release-kit.json)

Creates <kitDir>/ with:
  Debug/        dev configuration only (dev bundle ID, dev plist, test targets, demo schemes)
  Production/   product configuration only (product bundle ID, product plist, no test targets)
  plus each file in "docs" (metadata, video steps) and a README.

Neither folder holds the other's bundle IDs, team or Firebase plist; a leak scan fails the run if one does.
Files are copied from an allowlist (target sources, Info.plists, entitlements, "extra" paths), so
credentials (.env, .envrc), .git and package caches never reach the kit. The kit is deleted and rebuilt on every run.
"""
import json, os, plistlib, shutil, subprocess, sys
from pathlib import Path

SCHEME_ACTIONS = ("run", "test", "profile", "analyze", "archive")


def die(message):
    sys.exit(f"error: {message}")


def load_spec(root, spec_file):
    out = subprocess.run(["xcodegen", "dump", "--type", "json", "--spec", spec_file],
                         cwd=root, capture_output=True, text=True)
    if out.returncode != 0:
        die(f"xcodegen dump failed:\n{out.stderr}")
    return json.loads(out.stdout)


def flatten_settings(settings, config):
    """XcodeGen settings → one flat base for `config`; other configurations' values are dropped."""
    if not isinstance(settings, dict):
        return settings
    if "base" not in settings and "configs" not in settings:
        return settings
    flat = dict(settings.get("base", {}))
    for name, values in settings.get("configs", {}).items():
        if name.lower() == config.lower():
            flat.update(values)
    out = {"base": flat}
    if "groups" in settings:
        out["groups"] = settings["groups"]
    return out


def rewrite_strings(value, pairs):
    if isinstance(value, str):
        for old, new in pairs.items():
            value = value.replace(old, new)
        return value
    if isinstance(value, list):
        return [rewrite_strings(v, pairs) for v in value]
    if isinstance(value, dict):
        return {k: rewrite_strings(v, pairs) for k, v in value.items()}
    return value


def paths_of(target):
    """Every file or folder a target needs from disk."""
    found = []
    for source in target.get("sources", []):
        found.append(source if isinstance(source, str) else source["path"])
    for key in ("info", "entitlements"):
        if isinstance(target.get(key), dict) and target[key].get("path"):
            found.append(target[key]["path"])
    return found


def flavor_spec(spec, cfg, flavor, team):
    """One-configuration copy of the spec. flavor is the JSON block for Debug or Production."""
    config, preset = flavor["config"], flavor["preset"]
    out = json.loads(json.dumps(spec))
    out["configs"] = {config: preset}
    out["settings"] = flatten_settings(out.get("settings", {}), config)
    base = out["settings"]["base"]
    base["CODE_SIGN_STYLE"] = "Manual"  # never Automatic (user rule); the simulator needs no signing
    if team:
        base["DEVELOPMENT_TEAM"] = team
    else:
        base.pop("DEVELOPMENT_TEAM", None)
    for key, value in flavor.get("settings", {}).items():
        base[key] = value

    drop = set(flavor.get("dropTargets", []))
    out["targets"] = {name: t for name, t in out["targets"].items() if name not in drop}
    for target in out["targets"].values():
        if "settings" in target:
            target["settings"] = flatten_settings(target["settings"], config)
        target["dependencies"] = [d for d in target.get("dependencies", []) if d.get("target") not in drop]
        if not target["dependencies"]:
            target.pop("dependencies")
        props = target.get("info", {}).get("properties")
        if props is not None:
            props.update(flavor.get("info", {}))

    schemes = out.get("schemes", {})
    for scheme in schemes.values():
        scheme["build"]["targets"] = {n: v for n, v in scheme["build"]["targets"].items() if n not in drop}
        for action in SCHEME_ACTIONS:
            block = scheme.setdefault(action, {})
            block["config"] = config  # XcodeGen assumes "Debug"/"Release" otherwise and crashes when one is missing.
            if action == "test":
                block["targets"] = [t for t in block.get("targets", []) if (t if isinstance(t, str) else t["name"]) not in drop]
                if not block["targets"]:
                    block.pop("targets")
    for name, args in flavor.get("schemes", {}).items():
        base_scheme = json.loads(json.dumps(next(iter(schemes.values()))))
        base_scheme.pop("test", None)
        base_scheme["test"] = {"config": config}
        base_scheme["run"] = {"config": config, "commandLineArguments": {a: True for a in args}}
        schemes[name] = base_scheme
    out["schemes"] = schemes
    return rewrite_strings(out, cfg.get("rewrite", {}))


def to_yaml(value, indent=0):
    """Small YAML writer: JSON-quoted scalars keep every value exact."""
    pad = "  " * indent
    lines = []
    if isinstance(value, dict):
        for key, item in value.items():
            k = json.dumps(key)
            if isinstance(item, (dict, list)) and item:
                lines.append(f"{pad}{k}:")
                lines.append(to_yaml(item, indent + 1))
            else:
                lines.append(f"{pad}{k}: {scalar(item)}")
    else:
        for item in value:
            if isinstance(item, (dict, list)) and item:
                body = to_yaml(item, indent + 1).lstrip()
                lines.append(f"{pad}- {body}")
            else:
                lines.append(f"{pad}- {scalar(item)}")
    return "\n".join(lines)


def scalar(item):
    if isinstance(item, str) and "\n" in item:
        return json.dumps(item)
    if item == {}:
        return "{}"
    if item == []:
        return "[]"
    return json.dumps(item)


def copy_path(root, dest, rel):
    src = root / rel
    if not src.exists():
        die(f"{rel} is listed but missing")
    target = dest / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    if src.is_dir():
        shutil.copytree(src, target, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".DS_Store", "xcuserdata", "build"))
    else:
        shutil.copy2(src, target)


def bundle_id(spec, target_name):
    """The target's PRODUCT_BUNDLE_IDENTIFIER with $(VAR) / ${VAR} filled from the project base settings."""
    base = spec["settings"]["base"]
    target = spec["targets"].get(target_name, {})
    value = target.get("settings", {}).get("base", {}).get("PRODUCT_BUNDLE_IDENTIFIER") \
        or base.get("PRODUCT_BUNDLE_IDENTIFIER", "?")
    for key, val in base.items():
        value = value.replace(f"$({key})", str(val)).replace(f"${{{key}}}", str(val))
    return value


def readme(cfg, name, flavor, spec):
    app, config = cfg["app"], flavor["config"]
    ids = ", ".join(f"`{bundle_id(spec, t)}` ({t})" for t in spec["targets"]
                    if spec["targets"][t].get("type", "").startswith(("application", "app-extension")))
    team = flavor.get("team")
    signing = (f"manual, team `{team}`; the simulator needs no signing, a device build needs a manual profile" if team else
               "manual, no team set. Choose your team and distribution profile under Signing & Capabilities for every app and extension target")
    lines = [f"# {app}: {name}", "", flavor.get("purpose", ""), "",
             f"- One Xcode configuration: **{config}**. Nothing from the other configuration is in this folder.",
             f"- Bundle IDs: {ids}.", f"- Signing: {signing}.",
             f"- Firebase: `{cfg['plistDest']}`, copied into the app at build time."]
    if flavor.get("info"):
        lines.append("- Preset for this folder: " + ", ".join(f"`{k}` = `{v}`" for k, v in flavor["info"].items()) + ".")
    if flavor.get("schemes"):
        lines += ["", "## Schemes", ""]
        lines += [f"- **{s}**: launches with `{' '.join(a)}`." for s, a in flavor["schemes"].items()]
    lines += ["", "## Use", "", f"1. Open the `.xcodeproj` in Xcode; no command is needed, it is already generated. Swift packages download on first open."]
    lines += [f"{i}. {step}" for i, step in enumerate(flavor.get("steps", []), start=2)]
    lines += ["", "The project file is generated from `project.yml` (XcodeGen); editing in Xcode directly also works."]
    if flavor.get("notes"):
        lines += ["", *flavor["notes"]]
    return "\n".join(lines) + "\n"


def optimise(folder):
    """Lossless oxipng pass. --nc keeps RGB (no palette/grey/alpha), as App Store Connect expects."""
    pngs = sorted(str(p) for p in folder.rglob("*.png"))
    if not pngs:
        die(f"no PNGs in {folder}")
    before = sum(os.path.getsize(p) for p in pngs)
    run = subprocess.run(["oxipng", "-o", "4", "--strip", "safe", "--nc", "-q", *pngs], capture_output=True, text=True)
    if run.returncode != 0:
        die(f"oxipng failed:\n{run.stderr}")
    after = sum(os.path.getsize(p) for p in pngs)
    for p in pngs:
        info = subprocess.run(["sips", "-g", "hasAlpha", p], capture_output=True, text=True).stdout
        if "hasAlpha: yes" in info:
            die(f"{p} has an alpha channel; App Store Connect rejects it")
    print(f"  screenshots: {len(pngs)} PNGs, {before / 1e6:.1f} MB → {after / 1e6:.1f} MB (oxipng)")


def plist_values(path):
    with open(path, "rb") as f:
        data = plistlib.load(f)
    return [str(data[k]) for k in ("BUNDLE_ID", "GOOGLE_APP_ID") if data.get(k)]


def scan(folder, forbidden):
    hits = []
    for path in folder.rglob("*"):
        if not path.is_file() or path.suffix.lower() in {".png", ".jpg", ".jpeg", ".mp4", ".mov"}:
            continue
        try:
            text = path.read_text(errors="ignore")
        except OSError:
            continue
        hits += [f"{path.relative_to(folder)}: {word}" for word in forbidden if word and word in text]
    return hits


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    cfg_path = root / "release-kit.json"
    if not cfg_path.exists():
        die(f"{cfg_path} not found (see the app-release-kit skill for its format)")
    cfg = json.loads(cfg_path.read_text())
    spec = load_spec(root, cfg.get("spec", "project.yml"))
    kit = root / cfg["kitDir"]
    flavors = {"Debug": cfg["debug"], "Production": cfg["production"]}

    # What each side must never contain: the other side's differing settings, team and plist IDs.
    own = {}
    for name, flavor in flavors.items():
        values = dict(spec.get("settings", {}).get("configs", {}).get(flavor["config"], {}))
        words = {str(v) for v in values.values() if isinstance(v, str)}
        if flavor.get("team"):
            words.add(flavor["team"])
        words.update(plist_values(root / flavor["plist"]))
        words.update(flavor.get("ownWords", []))
        own[name] = words
    shared = own["Debug"] & own["Production"]
    forbidden = {"Debug": own["Production"] - shared, "Production": own["Debug"] - shared}

    if kit.exists():
        shutil.rmtree(kit)
    for name, flavor in flavors.items():
        dest = kit / name
        dest.mkdir(parents=True)
        out = flavor_spec(spec, cfg, flavor, flavor.get("team", ""))
        rels = {p for t in out["targets"].values() for p in paths_of(t)} | set(flavor.get("extra", []))
        for rel in sorted(rels):
            copy_path(root, dest, rel)
        plist_dest = dest / cfg["plistDest"]
        plist_dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(root / flavor["plist"], plist_dest)
        header = f"# Generated by release_kit.py from {cfg.get('spec', 'project.yml')}: {name} only ({flavor['config']} configuration).\n"
        (dest / "project.yml").write_text(header + to_yaml(out) + "\n")
        (dest / ".gitignore").write_text("build/\nDerivedData/\nxcuserdata/\n*.xcresult\n.DS_Store\n")
        (dest / "README.md").write_text(readme(cfg, name, flavor, out))
        gen = subprocess.run(["xcodegen", "generate"], cwd=dest, capture_output=True, text=True)
        if gen.returncode != 0:
            die(f"xcodegen generate failed in {name}:\n{gen.stdout}{gen.stderr}")

    for out_name, src in cfg.get("docs", {}).items():
        shutil.copy2(root / src, kit / out_name)
    shots = cfg.get("screenshots")
    if shots:
        shutil.copytree(root / shots["from"], kit / shots["to"], ignore=shutil.ignore_patterns(".DS_Store"))
        optimise(kit / shots["to"])

    problems = []
    for name in flavors:
        problems += [f"{name}/{hit}" for hit in scan(kit / name, forbidden[name])]
        plists = list((kit / name).rglob("GoogleService-Info.plist"))
        if len(plists) != 1:
            problems.append(f"{name}: expected 1 GoogleService-Info.plist, found {len(plists)}")
    for doc in cfg.get("docs", {}):
        problems += [f"{doc}: {w}" for w in forbidden["Debug"] | forbidden["Production"] if w in (kit / doc).read_text()]
    if problems:
        die("leak scan failed:\n  " + "\n  ".join(problems))
    print(f"OK: {kit}")
    for name in flavors:
        print(f"  {name}/  forbidden-word scan clean ({len(forbidden[name])} words)")


if __name__ == "__main__":
    main()
