from __future__ import annotations

import re
import sys
import tomllib
from collections.abc import Callable, Iterator
from pathlib import Path
from typing import Any

import yaml
from manifests import MANIFEST_ROOTS, ROOT, Document, Documents, Violation, manifests
from policy_omni import omni_topology_in_sync, terraform_machine_set_id

WILDCARD_SECRET = "harville-wildcard-shared-tls"


def vendored() -> set[Path]:
    excluded = tomllib.loads((ROOT / "xfmt.toml").read_text())["exclude"]
    paths = {Path(entry.removeprefix("/")) for entry in excluded if entry.startswith("/")}
    return {path for path in paths if path.parts[0] in MANIFEST_ROOTS}


def of_kind(documents: Documents, kind: str) -> Iterator[tuple[Path, Document]]:
    return ((path, doc) for path, doc in documents if doc.get("kind") == kind)


def name(document: Document) -> str:
    return f"{document['kind']} {document['metadata']['name']}"


def helmrelease_crds(documents: Documents) -> Iterator[Violation]:
    for path, release in of_kind(documents, "HelmRelease"):
        for phase in ("install", "upgrade"):
            if release["spec"].get(phase, {}).get("crds") != "CreateReplace":
                message = (
                    f"{name(release)}: set spec.{phase}.crds: CreateReplace so Flux "
                    "updates CRDs shipped in the chart's crds/ directory."
                )
                yield path, message


STANDARD_REMEDIATION = {
    "install": {"retries": 3},
    "upgrade": {"retries": 1, "remediateLastFailure": True, "strategy": "rollback"},
}


def helmrelease_remediation(documents: Documents) -> Iterator[Violation]:
    for path, release in of_kind(documents, "HelmRelease"):
        for phase, expected in STANDARD_REMEDIATION.items():
            if release["spec"].get(phase, {}).get("remediation") != expected:
                message = (
                    f"{name(release)}: set spec.{phase}.remediation to {expected}, "
                    "the standard block every HelmRelease uses."
                )
                yield path, message


def helmrelease_chart_version(documents: Documents) -> Iterator[Violation]:
    for path, release in of_kind(documents, "HelmRelease"):
        chart = release["spec"].get("chart", {}).get("spec", {})
        if chart.get("sourceRef", {}).get("kind") != "HelmRepository":
            continue
        version = str(chart.get("version", "")).strip()
        if version in ("", "*") or not re.search(r"[<>~^]", version):
            message = (
                f"{name(release)}: chart version {version or '(none)'!r} must be a "
                "semver range that admits compatible updates and stops before the "
                'next breaking version, such as ">=1.11.0 <2.0.0".'
            )
            yield path, message


def ingress_tls(documents: Documents) -> Iterator[Violation]:
    for path, ingress in of_kind(documents, "Ingress"):
        spec = ingress["spec"]
        hosts = {rule["host"] for rule in spec.get("rules", []) if "host" in rule}
        tls = spec.get("tls") or []
        missing = hosts - {host for entry in tls for host in entry.get("hosts", [])}
        if missing:
            message = (
                f"{name(ingress)}: list {sorted(missing)} under spec.tls[].hosts; "
                "websecure is Traefik's only entrypoint."
            )
            yield path, message
        if any("secretName" in entry for entry in tls):
            message = (
                f"{name(ingress)}: drop spec.tls[].secretName; the default TLSStore "
                "in infrastructure/certificates serves the wildcard certificate."
            )
            yield path, message


def wildcard_secret_name(documents: Documents) -> Iterator[Violation]:
    for path, document in documents:
        if document.get("kind") in ("Certificate", "TLSStore"):
            continue
        if WILDCARD_SECRET in yaml.safe_dump(document):
            message = (
                f"{name(document)}: drop the reference to {WILDCARD_SECRET}; the "
                "default TLSStore serves it to every Ingress, chart-rendered ones too."
            )
            yield path, message


def covers(pattern: str, host: str) -> bool:
    if pattern.startswith("*."):
        return host.partition(".")[2] == pattern[2:]
    return host == pattern


def ingress_hosts(documents: Documents) -> Iterator[Violation]:
    names = [
        dns_name
        for _, certificate in of_kind(documents, "Certificate")
        if certificate["spec"].get("secretName") == WILDCARD_SECRET
        for dns_name in certificate["spec"].get("dnsNames", [])
    ]
    for path, ingress in of_kind(documents, "Ingress"):
        for rule in ingress["spec"].get("rules", []):
            host = rule.get("host", "")
            internal = host.partition(".")[2].startswith("int.")
            expected = "traefik-internal" if internal else "traefik-public"
            if ingress["spec"].get("ingressClassName") != expected:
                message = (
                    f"{name(ingress)}: host {host} needs ingressClassName {expected}; "
                    "*.int.* hosts are LAN-only, every other host is public."
                )
                yield path, message
            if not any(covers(pattern, host) for pattern in names):
                message = (
                    f"{name(ingress)}: no dnsName of the {WILDCARD_SECRET} Certificate "
                    f"covers {host}; add its domain to the Certificate in "
                    "infrastructure/certificates/certificates/app/."
                )
                yield path, message


def namespace_pod_security(documents: Documents) -> Iterator[Violation]:
    levels = ("privileged", "baseline", "restricted")
    for path, namespace in of_kind(documents, "Namespace"):
        if path in vendored():
            continue
        labels = namespace["metadata"].get("labels", {})
        for mode in ("enforce", "warn", "audit"):
            if labels.get(f"pod-security.kubernetes.io/{mode}") not in levels:
                message = (
                    f"{name(namespace)}: set pod-security.kubernetes.io/{mode}. Use "
                    "enforce: baseline with warn and audit: restricted, or privileged "
                    "only when a pod needs host access, which Talos blocks otherwise."
                )
                yield path, message


POD_SPEC_PATHS = {
    "Deployment": ("spec", "template", "spec"),
    "StatefulSet": ("spec", "template", "spec"),
    "DaemonSet": ("spec", "template", "spec"),
    "Job": ("spec", "template", "spec"),
    "CronJob": ("spec", "jobTemplate", "spec", "template", "spec"),
}


def workload_seccomp(documents: Documents) -> Iterator[Violation]:
    excluded = vendored()
    for path, workload in documents:
        keys = POD_SPEC_PATHS.get(workload.get("kind", ""))
        if not keys or path in excluded:
            continue
        pod: Any = workload
        for key in keys:
            pod = pod[key]
        profile = pod.get("securityContext", {}).get("seccompProfile", {})
        if profile.get("type") != "RuntimeDefault":
            message = (
                f"{name(workload)}: set securityContext.seccompProfile.type: "
                "RuntimeDefault on the pod spec, not only on containers."
            )
            yield path, message


def kustomize_files(directory: Path) -> set[Path]:
    kustomization = directory / "kustomization.yaml"
    if not kustomization.exists():
        return set(directory.rglob("*.yaml"))
    spec = yaml.safe_load(kustomization.read_text())
    entries = [
        *spec.get("resources", []),
        *spec.get("components", []),
        *spec.get("configurations", []),
        *(patch["path"] for patch in spec.get("patches", []) if "path" in patch),
        *(
            file.rpartition("=")[2]
            for generator in spec.get("configMapGenerator", []) + spec.get("secretGenerator", [])
            for file in generator.get("files", [])
        ),
    ]
    files = {kustomization}
    for entry in entries:
        target = (directory / entry).resolve()
        files |= kustomize_files(target) if target.is_dir() else {target}
    return files


def flux_roots(documents: Documents) -> Iterator[tuple[Path, Document, set[Path]]]:
    for path, document in documents:
        spec = document.get("spec", {})
        if document.get("kind") == "FluxInstance":
            yield path, document, kustomize_files(ROOT / spec["sync"]["path"])
        elif (
            document.get("kind") == "Kustomization"
            and document["apiVersion"].startswith("kustomize.toolkit.fluxcd.io/")
            and spec["sourceRef"]["name"] == "flux-system"
        ):
            yield path, document, kustomize_files(ROOT / spec["path"])


def manifests_reachable(documents: Documents) -> Iterator[Violation]:
    reached = {file for _, _, files in flux_roots(documents) for file in files}
    for root_name in MANIFEST_ROOTS:
        for file in sorted((ROOT / root_name).rglob("*.yaml")):
            if file not in reached:
                message = (
                    "no Flux Kustomization reaches this file, so Flux never applies "
                    "it. List it under resources in its kustomization.yaml, and list "
                    "a new namespace folder in clusters/homelab/apps or infra."
                )
                yield file.relative_to(ROOT), message


SOPS_DECRYPTION = {"provider": "sops", "secretRef": {"name": "sops-age"}}


def encrypted(file: Path) -> bool:
    return file.name.endswith(".sops.yaml") or "secrets" in file.parts


def kustomization_decryption(documents: Documents) -> Iterator[Violation]:
    for path, document, files in flux_roots(documents):
        decryption = document["spec"].get("decryption")
        if decryption != SOPS_DECRYPTION and any(encrypted(file) for file in files):
            message = (
                f"{name(document)} applies SOPS-encrypted files; set "
                f"spec.decryption to {SOPS_DECRYPTION}."
            )
            yield path, message


def plaintext_values(value: Any) -> Iterator[str]:
    if isinstance(value, dict):
        for child in value.values():
            yield from plaintext_values(child)
    elif not str(value).startswith("ENC["):
        yield str(value)


def secrets_encrypted(documents: Documents) -> Iterator[Violation]:
    files = [
        file
        for file in ROOT.rglob("*.yaml")
        if not any(part.startswith(".") for part in file.relative_to(ROOT).parts)
        if encrypted(file.relative_to(ROOT))
    ]
    for file in sorted(files):
        path = file.relative_to(ROOT)
        fix = f"run `sops --encrypt --in-place {path}` from the repository root."
        for document in yaml.safe_load_all(file.read_text()):
            if "sops" not in document:
                yield path, f"no sops metadata; {fix}"
            for key in ("data", "stringData"):
                if any(plaintext_values(document.get(key) or {})):
                    yield path, f"{key} holds plaintext; {fix}"


def no_flux_bootstrap_manifests(documents: Documents) -> Iterator[Violation]:
    for file in sorted((ROOT / "clusters").rglob("gotk-*.yaml")):
        message = (
            "Flux Operator owns the controllers and root sync through "
            "clusters/homelab/flux-system/flux-instance.yaml; delete this CLI "
            "bootstrap manifest and never run `flux bootstrap`."
        )
        yield file.relative_to(ROOT), message


APP_ROOTS = ("apps", "infrastructure")


def source_locations(documents: Documents) -> Iterator[Violation]:
    for path, document in documents:
        kind = document.get("kind")
        if kind == "HelmRepository" and path.parts[:2] != ("infrastructure", "sources"):
            message = (
                f"{name(document)}: move it to infrastructure/sources/ and list it in "
                "that directory's kustomization.yaml."
            )
            yield path, message
        in_app = path.parts[0] in APP_ROOTS and path.parts[3:4] == ("app",)
        if kind == "GitRepository" and not in_app:
            message = (
                f"{name(document)}: move it into the app/ directory of the app or "
                "component that deploys from it."
            )
            yield path, message


def yaml_not_executable(documents: Documents) -> Iterator[Violation]:
    for file in sorted(ROOT.rglob("*.y*ml")):
        relative = file.relative_to(ROOT)
        hidden = any(part.startswith(".") for part in relative.parts[:-1])
        if not hidden and file.stat().st_mode & 0o111:
            yield relative, f"YAML must not be executable; run `chmod -x {relative}`."


def target_namespace_owns_namespaces(documents: Documents) -> Iterator[Violation]:
    for _, kustomization, files in flux_roots(documents):
        target = kustomization["spec"].get("targetNamespace")
        for file in sorted(files) if target else []:
            skipped = file.name == "kustomization.yaml" or encrypted(file)
            if file.suffix != ".yaml" or skipped:
                continue
            for document in yaml.safe_load_all(file.read_text()):
                if document and "namespace" in document.get("metadata", {}):
                    message = (
                        f"{name(document)}: drop metadata.namespace; "
                        f"{name(kustomization)} sets targetNamespace {target}."
                    )
                    yield file.relative_to(ROOT), message


def app_docs_list_hosts(documents: Documents) -> Iterator[Violation]:
    for path, ingress in of_kind(documents, "Ingress"):
        pages = [ROOT / "docs/apps" / f"{part}.md" for part in path.parts[1:3]]
        page = next((page for page in reversed(pages) if page.exists()), None)
        for rule in ingress["spec"].get("rules", []) if page else []:
            if rule["host"] not in page.read_text():
                message = (
                    f"{name(ingress)}: mention {rule['host']} in "
                    f"{page.relative_to(ROOT)}, the app's documentation page."
                )
                yield path, message


RULES: tuple[Callable[[Documents], Iterator[Violation]], ...] = (
    helmrelease_crds,
    helmrelease_remediation,
    helmrelease_chart_version,
    ingress_tls,
    wildcard_secret_name,
    ingress_hosts,
    namespace_pod_security,
    workload_seccomp,
    manifests_reachable,
    kustomization_decryption,
    secrets_encrypted,
    terraform_machine_set_id,
    omni_topology_in_sync,
    no_flux_bootstrap_manifests,
    source_locations,
    yaml_not_executable,
    target_namespace_owns_namespaces,
    app_docs_list_hosts,
)


def main() -> int:
    documents = list(manifests())
    violations = [
        (rule.__name__, path, message) for rule in RULES for path, message in rule(documents)
    ]
    for rule_name, path, message in violations:
        print(f"{path}: [{rule_name}] {message}")
    if violations:
        print(f"{len(violations)} policy violation(s).", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
