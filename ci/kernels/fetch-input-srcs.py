#!/usr/bin/env python3
"""Récupère les inputSrcs du closure du noyau depuis les caches binaires.

`nix derivation add` exige que les inputSrcs soient déjà valides dans le store.
Les .drv du closure sont publics ; on sonde les narinfo en parallèle puis on
batch-copy depuis le premier cache qui les sert.
"""
import concurrent.futures
import json
import subprocess
import sys
import urllib.request

CACHES = [
    "https://cache.nixos.org",
    "https://nixelec.cachix.org",
    "https://havenos.cachix.org",
]


def sources():
    s = set()
    for line in open(sys.argv[1]):
        s.update(json.loads(line).get("inputs", {}).get("srcs", []))
    s.update(json.load(open(sys.argv[2])).get("inputs", {}).get("srcs", []))
    return sorted(s)


def probe(src):
    h = src.split("/")[-1].split("-")[0]
    for cache in CACHES:
        try:
            req = urllib.request.Request(f"{cache}/{h}.narinfo", method="HEAD")
            with urllib.request.urlopen(req, timeout=10) as r:
                if r.status == 200:
                    return cache, f"/nix/store/{src}"
        except Exception:
            continue
    return None, f"/nix/store/{src}"


def main():
    srcs = sources()
    print(f"inputSrcs: {len(srcs)}", flush=True)
    groups = {c: [] for c in CACHES}
    missing = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=24) as ex:
        for cache, path in ex.map(probe, srcs):
            if cache:
                groups[cache].append(path)
            else:
                missing.append(path)
    for cache, paths in groups.items():
        print(f"{cache}: {len(paths)}", flush=True)
        for i in range(0, len(paths), 100):
            subprocess.run(
                ["nix", "copy", "--from", cache, "--no-check-sigs"] + paths[i : i + 100],
                check=True,
            )
    if missing:
        print(f"absents de tous les caches: {len(missing)}", flush=True)
        for p in missing[:10]:
            print(" ", p, flush=True)
        sys.exit(1)


if __name__ == "__main__":
    main()
