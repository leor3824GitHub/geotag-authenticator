"""Shared vector: the mobile app must produce the same canonical string for the same fields."""

import json
from pathlib import Path

from manifest import canonical_json, parse_manifest, verify_signature

VECTOR = json.loads((Path(__file__).parent / "manifest_v1.json").read_text(encoding="utf-8"))


def test_manifest_vector():
    assert canonical_json(VECTOR["fields"]) == VECTOR["canonical"]
    manifest = parse_manifest(VECTOR["canonical"])
    verify_signature(VECTOR["canonical"], manifest, VECTOR["signature"], VECTOR["public_key"])
