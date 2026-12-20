import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

# The traits simflow's packages/ios-runtime/swift/Package.swift and Apps/Package.swift pass; a bundle with others
# would hold different code from the source build simflow runs on a Mac.
TRAITS = {"SwiftUIWeb": ["FoundationFormats", "DecimalFormatting"], "Shadows": ["DecimalFormatting"], "UIKitWeb": ["FoundationFormats"]}
PATHS = {"SwiftUIWeb": ".", "Shadows": "Packages/Shadows", "UIKitWeb": "Packages/UIKitWeb"}
TRIPLE = "wasm32-unknown-wasip1"


def products(path):
    lines = [line.split() for line in Path(path).read_text().splitlines() if line.strip() and not line.startswith("#")]
    return [(package, product) for package, product in lines]


def stub_target(package, product):
    return f"Link_{package}_{product}"


def javascriptkit(root):
    pins = json.loads((root / "Package.resolved").read_text())["pins"]
    return next(pin["state"]["version"] for pin in pins if pin["identity"] == "javascriptkit")


def stub(args):
    root, out = Path(args.root).resolve(), Path(args.out)
    lines = ["// swift-tools-version: 6.1", "import PackageDescription", "let package = Package(",
             '    name: "WasmFrameworks",', "    platforms: [.macOS(.v14)],", "    dependencies: ["]
    for name, path in PATHS.items():
        traits = ", ".join(f'"{trait}"' for trait in TRAITS[name])
        lines.append(f'        .package(name: "{name}", path: "{(root / path).resolve()}", traits: [{traits}]),')
    lines.append(f'        .package(url: "https://github.com/swiftwasm/JavaScriptKit.git", exact: "{javascriptkit(root)}"),')
    lines += ["    ],", "    targets: ["]
    for package, product in products(args.products):
        name = stub_target(package, product)
        (out / "Sources" / name).mkdir(parents=True)
        (out / "Sources" / name / "main.swift").write_text("")
        lines.append(f'        .executableTarget(name: "{name}", dependencies: [.product(name: "{product}", package: "{package}")]),')
    lines += ["    ]", ")", ""]
    (out / "Package.swift").write_text("\n".join(lines))
    # The fork's pins, so the bundle compiles the versions a source build of the fork resolves, not the newest ones.
    shutil.copy2(root / "Package.resolved", out / "Package.resolved")


def swiftpm_json(package, *command):
    return json.loads(subprocess.run(["swift", "package", "--package-path", str(package), *command],
                                     check=True, capture_output=True, text=True).stdout)


def c_targets(stub_dir):
    packages, pending = set(), [swiftpm_json(stub_dir, "show-dependencies", "--format", "json")]
    while pending:
        node = pending.pop()
        packages.add(node["path"])
        pending += node["dependencies"]
    found = {}
    for package in sorted(packages):
        for target in swiftpm_json(package, "dump-package")["targets"]:
            directory = Path(package) / (target.get("path") or f"Sources/{target['name']}")
            found[target["name"]] = directory / (target.get("publicHeadersPath") or "include")
    return found


def copy_c_module(module, include, dest):
    if not include.is_dir():
        return
    shutil.copytree(include, dest)
    if (dest / "module.modulemap").exists():
        return
    if (dest / f"{module}.h").exists():
        umbrella = f'umbrella header "{module}.h"'
    elif (dest / module / f"{module}.h").exists():
        umbrella = f'umbrella header "{module}/{module}.h"'
    else:
        umbrella = 'umbrella "."'
    (dest / "module.modulemap").write_text(f"module {module} {{\n    {umbrella}\n    export *\n}}\n")


def pack(args):
    root, stub_dir, out = Path(args.root).resolve(), Path(args.stub), Path(args.out)
    build = stub_dir / ".build" / TRIPLE / "release"
    bundle = out / "bundle"
    shutil.rmtree(bundle, ignore_errors=True)
    for part in ("Modules", "lib", "include"):
        (bundle / part).mkdir(parents=True)
    objects, lines = {}, []
    for package, product in products(args.products):
        name, modules = stub_target(package, product), []
        for line in (build / f"{name}.product" / "Objects.LinkFileList").read_text().splitlines():
            path = line.strip().strip("'\"")
            module = re.search(r"/release/([^/]+)\.build/", path).group(1)
            if module == name:
                continue
            objects.setdefault(module, set()).add(path)
            if module not in modules:
                modules.append(module)
        lines.append(" ".join([f"{package}/{product}", *modules]))
    headers = c_targets(stub_dir)
    archiver = shutil.which("llvm-ar") or sys.exit("bundle.py: no llvm-ar on PATH; activate the Swift toolchain first")
    for module, paths in sorted(objects.items()):
        # q, not r: r replaces a member of the same file name, and two C files of one target may share a name.
        subprocess.run([archiver, "qcs", str(bundle / "lib" / f"lib{module}.a"), *sorted(paths)], check=True)
        swiftmodule = build / "Modules" / f"{module}.swiftmodule"
        if swiftmodule.is_file():
            shutil.copy2(swiftmodule, bundle / "Modules")
        elif module in headers:
            copy_c_module(module, headers[module], bundle / "include" / module)
        else:
            sys.exit(f"bundle.py: {module} has no {swiftmodule.name} and is no C target of the packages built")
    (bundle / "products.txt").write_text("\n".join(lines) + "\n")
    # actions/checkout in a container with no git downloads the tree without its .git folder.
    commit = os.environ.get("GITHUB_SHA") or subprocess.run(
        ["git", "-C", str(root), "rev-parse", "HEAD"], check=True, capture_output=True, text=True).stdout.strip()
    manifest = {"commit": commit, "swift": (root / ".swift-version").read_text().strip(), "sdk": args.sdk,
                "sdkSha256": args.sdk_sha256, "flags": args.flags, "javascriptkit": javascriptkit(root), "traits": TRAITS}
    (bundle / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    tar = out / "swiftui-web-wasm.tar.gz"
    with tarfile.open(tar, "w:gz") as archive:
        for path in sorted(bundle.rglob("*")):
            archive.add(path, arcname=str(path.relative_to(bundle)), recursive=False)
    digest = hashlib.sha256(tar.read_bytes()).hexdigest()
    (out / f"{tar.name}.sha256").write_text(f"{digest}  {tar.name}\n")


parser = argparse.ArgumentParser(description="the two halves of build.sh")
commands = parser.add_subparsers(dest="command", required=True)
stub_command = commands.add_parser("stub")
pack_command = commands.add_parser("pack")
for command in (stub_command, pack_command):
    command.add_argument("--root", required=True)
    command.add_argument("--products", required=True)
stub_command.add_argument("--out", required=True)
for option in ("--stub", "--sdk", "--sdk-sha256", "--flags", "--out"):
    pack_command.add_argument(option, required=True)
parsed = parser.parse_args()
{"stub": stub, "pack": pack}[parsed.command](parsed)
