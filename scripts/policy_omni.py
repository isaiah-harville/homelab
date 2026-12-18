from __future__ import annotations

import re
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import yaml
from manifests import ROOT, Document, Documents, Violation


def terraform_machine_set_id(documents: Documents) -> Iterator[Violation]:
    for file in sorted((ROOT / "terraform").rglob("*.tf")):
        for match in re.finditer(r"omni_machine_set\.\w+\.name\b", file.read_text()):
            message = (
                f"{match.group()}: reference .id instead. Since provider "
                "0.1.0-beta.0 .name holds only the short name, and using it plans a "
                "replacement of every machine set node."
            )
            yield file.relative_to(ROOT), message


TEMPLATE = Path("talos/omni/cluster-template.yaml")
LOCALS = Path("terraform/omni/locals.tf")


def terraform_locals() -> dict[str, Any]:
    text = (ROOT / LOCALS).read_text()

    def find(key: str, pattern: str) -> str:
        match = re.search(rf"^\s*{key}\s*=\s*{pattern}", text, re.MULTILINE | re.DOTALL)
        if not match:
            raise SystemExit(f"{LOCALS}: no {key}; update scripts/check_policy.py.")
        return match.group(1)

    def strings(key: str) -> list[str]:
        return re.findall(r'"([^"]+)"', find(key, r"\[(.*?)\]"))

    install = re.findall(
        r'"([0-9a-f-]+)"\s*=\s*\{\s*file\s*=\s*"([^"]+)",\s*name\s*=\s*"([^"]+)"',
        text,
    )
    return {
        "talos version": "v" + find("talos_version", '"([^"]+)"'),
        "kubernetes version": "v" + find("k8s_version", '"([^"]+)"'),
        "control plane machines": sorted(strings("control_plane_nodes")),
        "worker machines": sorted(strings("worker_nodes")),
        "install patches": sorted((m, f"patches/{file}", n) for m, file, n in install),
    }


def template_topology() -> dict[str, Any]:
    by_kind: dict[str, list[Document]] = {}
    for document in yaml.safe_load_all((ROOT / TEMPLATE).read_text()):
        by_kind.setdefault(document["kind"], []).append(document)
    cluster = by_kind["Cluster"][0]
    return {
        "talos version": cluster["talos"]["version"],
        "kubernetes version": cluster["kubernetes"]["version"],
        "control plane machines": sorted(by_kind["ControlPlane"][0]["machines"]),
        "worker machines": sorted(by_kind["Workers"][0]["machines"]),
        "install patches": sorted(
            (machine["name"], patch["file"], patch["name"])
            for machine in by_kind["Machine"]
            for patch in machine.get("patches", [])
            if patch["file"].startswith("patches/install-")
        ),
    }


def omni_topology_in_sync(documents: Documents) -> Iterator[Violation]:
    template, terraform = template_topology(), terraform_locals()
    for field, ours in template.items():
        theirs = terraform[field]
        if ours == theirs:
            continue
        if isinstance(ours, list):
            ours = [item for item in ours if item not in theirs]
            theirs = [item for item in theirs if item not in template[field]]
        message = (
            f"{field} differ: {ours} here, {theirs} in {LOCALS}. Terraform and "
            "the cluster template must declare the same topology."
        )
        yield TEMPLATE, message
