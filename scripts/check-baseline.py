#!/usr/bin/env python3
"""Не даёт в исходный уровень нарушений попасть новым записям.

Исходный уровень — записанные старые нарушения, которые проверки пока
прощают. Он только снижается: записи можно убирать, добавлять нельзя.
Скрипт сравнивает рабочее дерево с основной веткой (по умолчанию
`origin/main`) и падает, если:

- в одном из переданных файлов исходного уровня или исключений появилась
  запись, которой в основной ветке не было. Сравниваются сами записи,
  а не их число: убрать одну старую и добавить одну новую тоже нельзя;
- появилась строка с пометкой «долг», которой не было (Markdown не считается);
- изменился коммит в `--new-from-rev` (golangci-lint).

Что считается записью:

- JSON: элемент списка вместе с путём к списку; у объекта с числовым полем
  `count` (ESLint) — путь к нему, столько раз, сколько указано в `count`;
- XML: элемент без вложенных элементов, без атрибутов с номерами строк
  и столбцов (они сдвигаются при правке кода);
- остальные файлы: непустая строка, кроме комментариев `#` и `//`.

Если файл с нарушениями переименован, его записи выглядят новыми. Это не
новое нарушение, но обновлять исходный уровень можно только по команде
владельца проекта: остановись и сообщи.

Файл, которого в основной ветке ещё нет, пропускается: так исходный уровень
создаётся. Если основной ветки нет (проект ещё не отправлен), скрипт
сообщает об этом и ничего не проверяет.

Запуск в `make check` из корня проекта:

    python3 scripts/check-baseline.py --base origin/main \\
        eslint-suppressions.json .dependency-cruiser-known-violations.json

Код возврата: 0 — новых записей нет; 1 — есть.

Нужна только стандартная библиотека Python.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path

DEBT = "долг"  # слово «долг»; записано кодами, чтобы сам скрипт его не содержал
DEBT_WORD = re.compile(rf"(?<!\w){DEBT}(?!\w)")
NEW_FROM_REV = re.compile(r"new-from-rev[\s=:\"']+([\w./~^-]+)")
SKIP_FOR_MARKS = (":(exclude)*.md", ":(exclude)scripts/check-baseline.py")
SHIFTING_ATTRIBUTES = {"line", "column", "lineNumber", "columnNumber", "startLine", "endLine"}
SHOWN = 10


def git(*arguments: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["git", *arguments], capture_output=True, text=True, check=False)


def json_entries(node: object, path: str, entries: Counter[str]) -> None:
    if isinstance(node, dict):
        if isinstance(node.get("count"), int):
            entries[path] += node["count"]
            return
        for key, value in node.items():
            json_entries(value, f"{path}/{key}", entries)
    elif isinstance(node, list):
        for item in node:
            entries[f"{path}: {json.dumps(item, sort_keys=True, ensure_ascii=False)}"] += 1


def xml_entries(element: ET.Element, path: str, entries: Counter[str]) -> None:
    path = f"{path}/{element.tag}"
    if len(element) == 0:
        attributes = {k: v for k, v in sorted(element.attrib.items()) if k not in SHIFTING_ATTRIBUTES}
        entries[f"{path} {attributes} {(element.text or '').strip()}"] += 1
    for child in element:
        xml_entries(child, path, entries)


def file_entries(name: str, text: str) -> Counter[str]:
    entries: Counter[str] = Counter()
    if name.endswith(".json"):
        if text.strip():
            json_entries(json.loads(text), "", entries)
    elif name.endswith(".xml"):
        xml_entries(ET.fromstring(text), "", entries)
    else:
        for line in text.splitlines():
            line = line.strip()
            if line and not line.startswith(("#", "//")):
                entries[line] += 1
    return entries


def grep_lines(pattern: str, base: str | None) -> list[tuple[str, str]]:
    """Пары «файл, строка» с образцом: в основной ветке или в рабочем дереве с новыми файлами."""
    where = [base] if base else ["--untracked"]
    result = git("grep", "-I", "-F", "-e", pattern, *where, "--", ".", *SKIP_FOR_MARKS)
    pairs = []
    for line in result.stdout.splitlines():
        if base:
            line = line.removeprefix(f"{base}:")
        path, _, text = line.partition(":")
        pairs.append((path, text))
    return pairs


def debt_lines(base: str | None) -> Counter[str]:
    return Counter(f"{path}: {text.strip()}" for path, text in grep_lines(DEBT, base) if DEBT_WORD.search(text))


def new_from_rev(base: str | None) -> set[str]:
    return {match for _, text in grep_lines("new-from-rev", base) for match in NEW_FROM_REV.findall(text)}


def describe(where: str, added: Counter[str]) -> str:
    items = list(added.elements())
    shown = "\n".join(f"    {item}" for item in items[:SHOWN])
    more = f"\n    … и ещё {len(items) - SHOWN}" if len(items) > SHOWN else ""
    return f"{where}: новых записей {len(items)}\n{shown}{more}"


def check_file(name: str, base: str) -> str | None:
    old = git("show", f"{base}:{name}")
    path = Path(name)
    if old.returncode != 0 or not path.exists():
        return None
    added = file_entries(name, path.read_text()) - file_entries(name, old.stdout)
    return describe(name, added) if added else None


def main(arguments: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Проверяет, что в исходный уровень нарушений не попали новые записи.")
    parser.add_argument("files", nargs="*", metavar="ФАЙЛ", help="файлы исходного уровня и исключений")
    parser.add_argument("--base", default="origin/main", help="с чем сравнивать (по умолчанию origin/main)")
    options = parser.parse_args(arguments)

    if git("rev-parse", "--verify", "--quiet", f"{options.base}^{{commit}}").returncode != 0:
        print(f"Нет {options.base}: сравнивать не с чем, проверка исходного уровня пропущена.", file=sys.stderr)
        return 0

    problems = [problem for name in options.files if (problem := check_file(name, options.base))]
    added_marks = debt_lines(None) - debt_lines(options.base)
    if added_marks:
        problems.append(describe(f"пометки «{DEBT}»", added_marks))
    old_rev, new_rev = new_from_rev(options.base), new_from_rev(None)
    if old_rev and old_rev != new_rev:
        problems.append(f"new-from-rev изменился: было {sorted(old_rev)}, стало {sorted(new_rev)}")

    for problem in problems:
        print(f"Исходный уровень вырос: {problem}", file=sys.stderr)
    if problems:
        print(
            "Исходный уровень только снижается. Новые нарушения исправь. Если запись лишь переехала"
            " (файл переименован), остановись и сообщи владельцу проекта.",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
