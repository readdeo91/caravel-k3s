#!/usr/bin/env python3
"""Checks the output of tests/render.yml: YAML and JSON must parse, manifests must have a kind and a name."""
import json
import sys

import yaml


class Loader(yaml.CSafeLoader if hasattr(yaml, "CSafeLoader") else yaml.SafeLoader):
    pass


def unique_mapping(loader, node, deep=False):
    seen = set()
    for key, _ in node.value:
        if key.tag == "tag:yaml.org,2002:merge":
            continue
        if key.value in seen:
            raise yaml.YAMLError(f"duplicate key {key.value!r} at line {key.start_mark.line + 1}")
        seen.add(key.value)
    return yaml.SafeLoader.construct_mapping(loader, node, deep)


Loader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG,
                       lambda loader, node: unique_mapping(loader, node, True))
Loader.add_constructor("tag:yaml.org,2002:value", lambda loader, node: node.value)

errors, manifests = [], 0
with open(sys.argv[1], encoding="utf-8") as handle:
    files = json.load(handle)

for path, text in sorted(files.items()):
    if not isinstance(text, str):       # Ansible already parsed a template that is pure JSON
        continue
    if path.endswith("/Chart.yaml"):
        continue
    try:
        if path.endswith(".json"):
            json.loads(text) if text.strip() else None
        elif path.endswith((".yaml", ".yml")):
            for doc in yaml.load_all(text, Loader=Loader):
                if not isinstance(doc, dict) or "apiVersion" not in doc:
                    continue
                manifests += 1
                if not doc.get("kind"):
                    errors.append(f"{path}: manifest without kind")
                elif doc["kind"] not in ("Kustomization", "List") and not doc.get("metadata", {}).get("name") \
                        and "generateName" not in doc.get("metadata", {}) and "metadata" in doc:
                    errors.append(f"{path}: {doc['kind']} without a name")
                if doc.get("kind") == "Application":
                    for source in doc["spec"].get("sources") or [doc["spec"].get("source") or {}]:
                        values = (source.get("helm") or {}).get("values")
                        if isinstance(values, str):
                            yaml.load(values, Loader=Loader)
    except (yaml.YAMLError, ValueError) as err:
        errors.append(f"{path}: {str(err).replace(chr(10), ' ')}")

print("\n".join(errors))
print(f"{sys.argv[1]}: {len(files)} files, {manifests} manifests, {len(errors)} errors")
sys.exit(1 if errors else 0)
