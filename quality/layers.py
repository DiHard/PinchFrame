"""Keep the folders of Native/Sources in the order that AGENTS.md describes.

They are compiled as one module, so the compiler accepts a reference in any direction.
"""

import re
import sys
from pathlib import Path

SOURCES = Path(__file__).parents[1] / "Native" / "Sources"
# What each folder may use.
ALLOWED: dict[str, set[str]] = {
    "Geometry": set(),
    "Shared": set(),
    "Capture": {"Geometry", "Shared"},
    "Video": {"Geometry", "Shared", "Capture"},
    "Update": {"Shared"},
    "App": {"Geometry", "Shared", "Capture", "Video", "Update"},
}
COMMENT_OR_TEXT = re.compile(r'//.*|"(?:\\.|[^"\\])*"')
DECLARATION = re.compile(
    r"^(?:@\w+ |final )*(?:class|struct|enum|protocol|typealias|func) (\w+)",
    re.MULTILINE,
)


def problems() -> list[str]:
    code = {
        path.relative_to(SOURCES): COMMENT_OR_TEXT.sub("", path.read_text("utf-8"))
        for path in sorted(SOURCES.rglob("*.swift"))
    }
    if not code:
        return [f"Нет исходников в {SOURCES}"]
    owners = {
        name: path.parts[0]
        for path, text in code.items()
        for name in DECLARATION.findall(text)
    }
    found: list[str] = []
    for path, text in code.items():
        folder = path.parts[0]
        if folder not in ALLOWED:
            found.append(f"{path}: положи файл в одну из папок: {', '.join(ALLOWED)}")
            continue
        for name in sorted(owners.keys() & set(re.findall(r"\w+", text))):
            if owners[name] not in ALLOWED[folder] | {folder}:
                found.append(f"{path}: {name} из {owners[name]} здесь недоступно")
    return found


if __name__ == "__main__":
    # An empty text would count as a failure.
    sys.exit("\n".join(problems()) or None)
