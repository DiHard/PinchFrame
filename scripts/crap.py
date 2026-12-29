#!/usr/bin/env python3
"""CRAP по функциям: сложность из отчёта lizard, покрытие из отчёта покрытия.

CRAP = сложность² × (1 − покрытие)³ + сложность.
Сложность — цикломатическая, покрытие — доля покрытых строк функции от 0 до 1.

Стандарт качества использует скрипт как отчёт: список самых рискованных функций
(раздел 13, этап 8). Запуск:

    uvx lizard --csv src > build/complexity.csv
    python3 scripts/crap.py --complexity build/complexity.csv \
        --coverage coverage/cobertura-coverage.xml --top 20

Без `--top` скрипт работает как проверка с порогом `--max` и исходным уровнем
(`--baseline`, `--write-baseline`, `--prune-baseline`); стандарт эти режимы
не использует.

Отчёт покрытия: Cobertura XML, JaCoCo XML или lcov. Можно указать несколько.
Файл, которого нет в отчёте покрытия, считается непокрытым.

Код возврата: 0 — нарушений нет; 1 — есть функции выше порога или лишние
записи в исходном уровне; 2 — ошибка во входных данных.

Нужна только стандартная библиотека Python.
"""

from __future__ import annotations

import argparse
import csv
import json
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path

# Порядок столбцов в `lizard --csv`, когда строки заголовков нет.
LIZARD_COLUMNS = [
    "NLOC", "CCN", "token", "PARAM", "length", "location",
    "file", "function", "long_name", "start", "end",
]

LineHits = dict  # номер строки -> число выполнений


class InputError(Exception):
    """Ошибка во входных данных: понятное сообщение и код возврата 2."""


@dataclass(frozen=True)
class Function:
    file: str
    name: str
    start: int
    end: int
    complexity: int

    @property
    def key(self) -> str:
        return f"{self.file}::{self.name}"


@dataclass(frozen=True)
class Scored:
    function: Function
    coverage: float
    crap: float


def normalize(path: str) -> str:
    """Приводит путь к виду `a/b/c.py`: прямые косые черты, без `./` в начале."""
    path = path.strip().replace("\\", "/")
    while path.startswith("./"):
        path = path[2:]
    return path


def read_functions(path: str) -> list[Function]:
    """Читает отчёт `lizard --csv` (со строкой заголовков или без неё)."""
    try:
        if path == "-":
            rows = list(csv.reader(sys.stdin))
        else:
            with open(path, newline="", encoding="utf-8") as handle:
                rows = list(csv.reader(handle))
    except OSError as error:
        raise InputError(f"не могу прочитать отчёт сложности {path}: {error}") from error

    rows = [row for row in rows if row]
    if not rows:
        return []

    columns = LIZARD_COLUMNS
    if not rows[0][0].strip().lstrip("-").isdigit():
        columns = [cell.strip() for cell in rows[0]]
        rows = rows[1:]
    index = {name: position for position, name in enumerate(columns)}
    missing = [name for name in ("CCN", "file", "function", "start", "end") if name not in index]
    if missing:
        raise InputError(f"в отчёте сложности {path} нет столбцов: {', '.join(missing)}")

    functions = []
    for number, row in enumerate(rows, start=1):
        try:
            functions.append(
                Function(
                    file=normalize(row[index["file"]]),
                    name=row[index["function"]].strip(),
                    start=int(row[index["start"]]),
                    end=int(row[index["end"]]),
                    complexity=int(row[index["CCN"]]),
                )
            )
        except (IndexError, ValueError) as error:
            raise InputError(f"отчёт сложности {path}, запись {number}: {error}") from error
    return functions


def _merge(target: dict, file: str, line: int, hits: int) -> None:
    lines = target.setdefault(normalize(file), {})
    lines[line] = max(lines.get(line, 0), hits)


def _read_cobertura(root: ET.Element, target: dict) -> None:
    sources = [source.text.strip() for source in root.iter("source") if source.text and source.text.strip()]
    prefix = sources[0].rstrip("/\\") + "/" if len(sources) == 1 else ""
    for cls in root.iter("class"):
        filename = cls.get("filename")
        if not filename:
            continue
        is_absolute = filename.startswith("/") or (len(filename) > 1 and filename[1] == ":")
        file = filename if is_absolute else prefix + filename
        for line in cls.iter("line"):
            _merge(target, file, int(line.get("number")), int(line.get("hits", "0")))


def _read_jacoco(root: ET.Element, target: dict) -> None:
    for package in root.iter("package"):
        package_name = package.get("name", "")
        for source in package.findall("sourcefile"):
            file = f"{package_name}/{source.get('name')}" if package_name else source.get("name")
            for line in source.findall("line"):
                _merge(target, file, int(line.get("nr")), int(line.get("ci", "0")))


def _read_lcov(path: str, target: dict) -> None:
    file = None
    with open(path, encoding="utf-8") as handle:
        for raw in handle:
            text = raw.strip()
            if text.startswith("SF:"):
                file = text[3:]
            elif text.startswith("DA:") and file is not None:
                parts = text[3:].split(",")
                _merge(target, file, int(parts[0]), int(float(parts[1])))
            elif text == "end_of_record":
                file = None


def read_coverage(paths: list[str]) -> dict:
    """Читает отчёты покрытия. Возвращает: путь файла -> {строка: число выполнений}."""
    target: dict = {}
    for path in paths:
        try:
            with open(path, "rb") as handle:
                head = handle.read(512).lstrip()
            if head.startswith(b"<"):
                root = ET.parse(path).getroot()
                if root.tag == "coverage":
                    _read_cobertura(root, target)
                elif root.tag == "report":
                    _read_jacoco(root, target)
                else:
                    raise InputError(f"{path}: неизвестный отчёт покрытия, корневой элемент <{root.tag}>")
            else:
                _read_lcov(path, target)
        except (OSError, ET.ParseError, ValueError, TypeError) as error:
            raise InputError(f"не могу прочитать отчёт покрытия {path}: {error}") from error
    return target


def _segments(path: str) -> list[str]:
    return [part for part in path.split("/") if part]


def find_lines(file: str, coverage: dict):
    """Находит строки файла в отчёте покрытия.

    Пути в отчётах записаны по-разному: от корня проекта, от папки исходников,
    от корня диска, от имени модуля. Поэтому файлы сопоставляются по общему
    окончанию пути: один путь должен быть окончанием другого.
    """
    if file in coverage:
        return coverage[file]
    wanted = _segments(file)
    best_length = 0
    best: list[str] = []
    for candidate in coverage:
        parts = _segments(candidate)
        length = min(len(parts), len(wanted))
        if length == 0 or parts[-length:] != wanted[-length:]:
            continue
        if length > best_length:
            best_length, best = length, [candidate]
        elif length == best_length:
            best.append(candidate)
    if not best:
        return None
    if len(best) > 1:
        raise InputError(
            f"файл {file} подходит к нескольким файлам отчёта покрытия: {', '.join(sorted(best))}. "
            "Запусти lizard из корня проекта."
        )
    return coverage[best[0]]


def score(function: Function, lines) -> Scored:
    executable = [] if lines is None else [n for n in range(function.start, function.end + 1) if n in lines]
    covered = sum(1 for n in executable if lines[n] > 0)
    coverage = covered / len(executable) if executable else 0.0
    crap = function.complexity ** 2 * (1 - coverage) ** 3 + function.complexity
    return Scored(function, coverage, crap)


def describe(item: Scored) -> str:
    function = item.function
    return (
        f"{function.file}:{function.start} {function.name} — CRAP {item.crap:.1f} "
        f"(сложность {function.complexity}, покрытие {item.coverage * 100:.0f} %)"
    )


def read_baseline(path: str) -> list[str]:
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise InputError(f"не могу прочитать исходный уровень {path}: {error}") from error
    if not isinstance(data, list) or not all(isinstance(item, str) for item in data):
        raise InputError(f"исходный уровень {path}: нужен список строк")
    return data


def write_baseline(path: str, keys) -> None:
    Path(path).write_text(json.dumps(sorted(set(keys)), ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def parse_arguments(argv):
    parser = argparse.ArgumentParser(description="CRAP по функциям: сложность из lizard, покрытие из отчёта покрытия.")
    parser.add_argument("--complexity", required=True, metavar="ФАЙЛ", help="отчёт `lizard --csv`; `-` — стандартный ввод")
    parser.add_argument("--coverage", required=True, nargs="+", metavar="ФАЙЛ", help="отчёт покрытия: Cobertura XML, JaCoCo XML или lcov")
    parser.add_argument("--max", type=float, default=30.0, metavar="ЧИСЛО", help="порог CRAP функции (по умолчанию 30)")
    parser.add_argument("--baseline", metavar="ФАЙЛ", help="исходный уровень: функции, которым превышение разрешено")
    parser.add_argument("--write-baseline", metavar="ФАЙЛ", help="записать нынешние нарушения как исходный уровень и выйти")
    parser.add_argument("--prune-baseline", metavar="ФАЙЛ", help="убрать из исходного уровня записи, которых больше нет среди нарушений, и выйти")
    parser.add_argument("--top", type=int, metavar="N", help="показать N функций с наибольшим CRAP и выйти")
    return parser.parse_args(argv)


def run(argv) -> int:
    arguments = parse_arguments(argv)
    functions = read_functions(arguments.complexity)
    coverage = read_coverage(arguments.coverage)

    cache: dict = {}
    scored = []
    for function in functions:
        if function.file not in cache:
            cache[function.file] = find_lines(function.file, coverage)
        scored.append(score(function, cache[function.file]))
    scored.sort(key=lambda item: (-item.crap, item.function.file, item.function.start))

    if arguments.top is not None:
        for item in scored[: arguments.top]:
            print(describe(item))
        return 0

    violations = [item for item in scored if item.crap > arguments.max]
    violating_keys = {item.function.key for item in violations}

    if arguments.write_baseline:
        write_baseline(arguments.write_baseline, violating_keys)
        print(f"CRAP: в исходный уровень записано функций: {len(violating_keys)}")
        return 0

    if arguments.prune_baseline:
        known = read_baseline(arguments.prune_baseline)
        kept = [key for key in known if key in violating_keys]
        write_baseline(arguments.prune_baseline, kept)
        print(f"CRAP: из исходного уровня убрано записей: {len(set(known)) - len(set(kept))}")
        return 0

    known = set(read_baseline(arguments.baseline)) if arguments.baseline else set()
    fresh = [item for item in violations if item.function.key not in known]
    stale = sorted(known - violating_keys)

    if fresh:
        print(f"CRAP выше {arguments.max:g} у функций: {len(fresh)}")
        for item in fresh:
            print(f"  {describe(item)}")
    if stale:
        print(f"В исходном уровне CRAP лишние записи: {len(stale)}. Убери их: --prune-baseline {arguments.baseline}")
        for key in stale:
            print(f"  {key}")
    if fresh or stale:
        return 1

    print(f"CRAP: проверено функций: {len(scored)}, выше {arguments.max:g} нет")
    return 0


def main() -> None:
    try:
        sys.exit(run(sys.argv[1:]))
    except InputError as error:
        print(f"crap.py: {error}", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
