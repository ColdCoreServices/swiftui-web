#!/usr/bin/env python3
import json
import os
import subprocess
import sys

source_root, tag, scheme_name = sys.argv[1:4]
with open(os.path.join(source_root, "swift/utils/update_checkout/update-checkout-config.json")) as f:
    config = json.load(f)

# Do not swap this loop for `update-checkout --clone --skip-history --tag`: after its shallow clone it runs
# `git fetch --tags --depth 1` in each repository, which downloads the tree of every tag: 1958 trees of
# llvm-project and 3111 of swift, where this loop downloads one tree per repository.
for name, scheme_ref in sorted(config["branch-schemes"][scheme_name]["repos"].items()):
    repo = config["repos"][name]
    path = os.path.join(source_root, name)
    if "Linux" not in repo.get("platforms", ["Linux"]) or os.path.isdir(os.path.join(path, ".git")):
        continue
    remote = config["https-clone-pattern"] % repo["remote"]["id"]
    tagged = subprocess.run(
        ["git", "ls-remote", "--tags", remote, "refs/tags/" + tag],
        check=True, capture_output=True, text=True,
    ).stdout.strip()
    ref = tag if tagged else scheme_ref
    print(f"{name}: {ref}", flush=True)
    subprocess.run(["git", "clone", "--quiet", "--depth", "1", "--branch", ref, remote, path], check=True)
