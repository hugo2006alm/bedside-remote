"""Require actual initial Bedside foreground before/after emulator screenshot."""

import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def validate_hierarchy(path: Path) -> None:
    if not 1 <= path.stat().st_size <= 2 * 1024 * 1024:
        raise ValueError("missing or oversized UI hierarchy")
    document = path.read_bytes()
    # UI Automator writes UTF-8 and no DTD/CDATA/entity definitions.
    if b"<!" in document or b"\0" in document:
        raise ValueError("unexpected XML declaration")
    document.decode("utf-8")
    root = ET.fromstring(document)
    if root.tag != "hierarchy" or len(root) != 1:
        raise ValueError("expected one active UI hierarchy root")
    nodes = list(root.iter("node"))
    if not 2 <= len(nodes) <= 4096 or any(node.tag != "node" for node in list(root.iter())[1:]):
        raise ValueError("invalid active UI hierarchy nodes")
    if any(node.get("package") != "com.bedside.remote" for node in nodes):
        # Keep raw synthetic XML for review; do not dump arbitrary node text.
        if any(node.get("package") == "android" and node.get("text") == "Pixel Launcher isn't responding" for node in nodes):
            raise ValueError("system Pixel Launcher ANR overlay owns active UI")
        raise ValueError("non-Bedside foreground or mixed UI hierarchy")
    labels = {node.get("content-desc") for node in nodes}
    if not {"Open devices", "Open media apps"} <= labels:
        raise ValueError("distribution initial remote accessibility anchors missing")


if __name__ == "__main__":
    try:
        validate_hierarchy(Path(sys.argv[1]))
    except (OSError, ValueError, UnicodeError, ET.ParseError) as error:
        print(f"Invalid distribution hierarchy ({sys.argv[2]}): {error}", file=sys.stderr)
        sys.exit(1)
    print(f"Verified Bedside distribution hierarchy ({sys.argv[2]}).")
