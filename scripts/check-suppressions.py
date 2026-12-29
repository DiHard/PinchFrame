#!/usr/bin/env python3
"""Находит отключения проверок без причины в Python, Kotlin и Swift.

Отключение допустимо только с причиной в той же строке. Причина — любые слова
после самого отключения:

    x = eval(text)  # noqa: S307 разбираем свой конфиг
    value = obj.attr  # type: ignore[attr-defined]  # заглушка библиотеки неполна
    @Suppress("MagicNumber") // число из спецификации протокола
    // swiftlint:disable:next force_cast - тип гарантирует фабрика

Запуск в `make check` из корня проекта:

    python3 scripts/check-suppressions.py

Без аргументов проверяет файлы, которые видит git (в индексе и новые,
кроме игнорируемых). Можно передать файлы или папки явно.

Код возврата: 0 — нарушений нет; 1 — найдены отключения без причины.

Нужна только стандартная библиотека Python.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

PYTHON = (".py", ".pyi")
KOTLIN = (".kt", ".kts")
SWIFT = (".swift",)

# Отключения Python: «noqa», «type: ignore», «pyright: ignore» вместе с кодами правил.
PY_DIRECTIVE = re.compile(
    r"^\s*(?:noqa(?::?\s*[A-Z]+[0-9]+(?:[\s,]+[A-Z]+[0-9]+)*)?"
    r"|(?:type|pyright):\s*ignore(?:\[[^\]]*\])?)",
    re.IGNORECASE,
)
KT_DIRECTIVE = re.compile(r"@(?:file:)?Suppress(?:Warnings)?\b")
SWIFT_DIRECTIVE = re.compile(r"//\s*swiftlint:disable(?::next|:this|:previous)?\b(.*)$")
SWIFT_REASON = re.compile(r"\s[-—]+\s+.*[^\W\d_]")
LETTER = re.compile(r"[^\W\d_]")


def python_violation(line: str) -> bool:
    """Есть отключение, а ни после него, ни в следующих комментариях строки нет слов."""
    segments = line.split("#")[1:]
    for index, segment in enumerate(segments):
        match = PY_DIRECTIVE.match(segment)
        if not match:
            continue
        rest = [segment[match.end():]] + [s for s in segments[index + 1:] if not PY_DIRECTIVE.match(s)]
        if not any(LETTER.search(part) for part in rest):
            return True
    return False


def kotlin_violation(line: str) -> bool:
    match = KT_DIRECTIVE.search(line)
    if not match:
        return False
    comment = line.find("//", match.end())
    return comment < 0 or not LETTER.search(line[comment + 2:])


def swift_violation(line: str) -> bool:
    match = SWIFT_DIRECTIVE.search(line)
    return bool(match) and not SWIFT_REASON.search(match.group(1))


def checker_for(path: Path):
    if path.suffix in PYTHON:
        return python_violation
    if path.suffix in KOTLIN:
        return kotlin_violation
    if path.suffix in SWIFT:
        return swift_violation
    return None


def git_files() -> list[Path]:
    output = subprocess.run(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"],
        capture_output=True, text=True, check=True,
    ).stdout
    return [Path(name) for name in output.split("\0") if name]


def expand(arguments: list[str]) -> list[Path]:
    if not arguments:
        return git_files()
    paths: list[Path] = []
    for argument in arguments:
        path = Path(argument)
        paths.extend(sorted(p for p in path.rglob("*") if p.is_file()) if path.is_dir() else [path])
    return paths


def main(arguments: list[str]) -> int:
    me = Path(__file__).resolve()
    found = 0
    for path in expand(arguments):
        check = checker_for(path)
        if check is None or not path.is_file() or path.resolve() == me:
            continue
        for number, line in enumerate(path.read_text(errors="replace").splitlines(), start=1):
            if check(line):
                print(f"{path}:{number}: отключение проверки без причины: {line.strip()}", file=sys.stderr)
                found += 1
    if found:
        print(f"Отключений без причины: {found}. Причину пиши в той же строке.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
