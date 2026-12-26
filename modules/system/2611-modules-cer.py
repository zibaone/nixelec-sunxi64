#!/usr/bin/env python3
"""Aligner `modules.order` / `modules.cer` d'un arbre pruné (contrat kmodigest 26.11).

Sous nixpkgs 26.11 :
  - `kernel/build.nix:543-548` remplace les `.ko.cer` individuels par
    `modules.cer`, concaténation d'un certificat DER par ligne de
    `modules.order` ;
  - `kmod/aggregator.nix:40-49` copie `modules.cer` du premier arbre de
    `system.modulesTree` (ici l'arbre pruné nixbian) puis ajoute les `.ko.cer`
    des modules externes en sautant `wc -l < modules.order` lignes de
    `modules.dep`.

Le pruner épinglé (`nixbian@1f3dcbd`) copie `modules.order` entier et ne
transmet pas `modules.cer` : on filtre les deux sur les modules réellement
présents dans l'arbre pruné, dans l'ordre d'origine de `modules.order`.
"""

import argparse
import os
import sys


def find_modules_root(base: str) -> str:
    version_dir = os.path.join(base, "lib", "modules")
    roots = (
        [
            os.path.join(version_dir, name)
            for name in sorted(os.listdir(version_dir))
            if os.path.isdir(os.path.join(version_dir, name))
        ]
        if os.path.isdir(version_dir)
        else []
    )
    if len(roots) != 1:
        sys.exit(
            f"❌ expected exactly one lib/modules/<version> in {base}, found {roots}"
        )
    return roots[0]


def split_der_certificates(data: bytes) -> list[bytes]:
    """Découpe les certificats X.509 DER concaténés par kmodigest."""
    certs = []
    pos = 0
    while pos < len(data):
        if pos + 2 > len(data) or data[pos] != 0x30:
            raise ValueError(f"invalid DER certificate tag at offset {pos}")
        first = data[pos + 1]
        if first < 0x80:
            length, header = first, 2
        else:
            count = first & 0x7F
            if count == 0 or count > 4 or pos + 2 + count > len(data):
                raise ValueError(f"invalid DER certificate length at offset {pos}")
            length = int.from_bytes(data[pos + 2 : pos + 2 + count], "big")
            header = 2 + count
        end = pos + header + length
        if end > len(data):
            raise ValueError(f"truncated DER certificate at offset {pos}")
        certs.append(data[pos:end])
        pos = end
    return certs


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pruned", required=True)
    parser.add_argument("--full", required=True)
    args = parser.parse_args()

    pruned_root = find_modules_root(args.pruned)
    full_root = find_modules_root(args.full)
    if os.path.basename(pruned_root) != os.path.basename(full_root):
        sys.exit("❌ kernel version mismatch between pruned and full modules trees")

    order_source = os.path.join(full_root, "modules.order")
    order_lines = []
    if os.path.isfile(order_source):
        with open(order_source, encoding="utf-8") as fh:
            order_lines = [line.strip() for line in fh if line.strip()]
    keep = [os.path.isfile(os.path.join(pruned_root, rel)) for rel in order_lines]

    with open(os.path.join(pruned_root, "modules.order"), "w", encoding="utf-8") as fh:
        for line, kept in zip(order_lines, keep):
            if kept:
                fh.write(line + "\n")

    cer_source = os.path.join(full_root, "modules.cer")
    if os.path.isfile(cer_source):
        with open(cer_source, "rb") as fh:
            certs = split_der_certificates(fh.read())
        if len(certs) != len(order_lines):
            sys.exit(
                f"❌ modules.cer: {len(certs)} certificats pour "
                f"{len(order_lines)} lignes de modules.order"
            )
        with open(os.path.join(pruned_root, "modules.cer"), "wb") as fh:
            for cert, kept in zip(certs, keep):
                if kept:
                    fh.write(cert)
    else:
        if any(keep):
            sys.exit(
                "❌ modules.cer absent de l'arbre noyau alors que des modules "
                "internes sont retenus"
            )
        # Aucun module : fichier vide pour que kmod/aggregator.nix ne tombe pas.
        with open(os.path.join(pruned_root, "modules.cer"), "wb"):
            pass

    # Disposition antérieure (certificats individuels), si présente.
    for rel, kept in zip(order_lines, keep):
        if kept:
            single = os.path.join(full_root, rel + ".cer")
            if os.path.isfile(single):
                dest = os.path.join(pruned_root, rel + ".cer")
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                with open(single, "rb") as src, open(dest, "wb") as dst:
                    dst.write(src.read())

    print(
        f"26.11 modules.cer: {sum(keep)}/{len(order_lines)} certificats "
        "alignés sur modules.order"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
