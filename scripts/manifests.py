from __future__ import annotations

from collections.abc import Iterator
from pathlib import Path
from typing import Any

import yaml

ROOT = Path(__file__).resolve().parent.parent
MANIFEST_ROOTS = ("apps", "clusters", "infrastructure")

Document = dict[str, Any]
Documents = list[tuple[Path, Document]]
Violation = tuple[Path, str]


def manifests() -> Iterator[tuple[Path, Document]]:
    for root_name in MANIFEST_ROOTS:
        for path in sorted((ROOT / root_name).rglob("*.yaml")):
            relative = path.relative_to(ROOT)
            if "secrets" in relative.parts or path.name.endswith(".sops.yaml"):
                continue

            try:
                documents = yaml.safe_load_all(path.read_text())
                for document in documents:
                    if isinstance(document, dict):
                        yield relative, document
            except yaml.YAMLError as error:
                raise RuntimeError(f"Unable to parse {relative}") from error
