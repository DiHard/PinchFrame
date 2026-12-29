# Стандарт качества кода: Swift

Редакция от 13.11.2026.

Часть стандарта для проектов на Swift. Общая часть — `docs/code-quality.md`; в скобках у заголовков — номера её разделов.

## Инструменты (раздел 3)

| Задача | Инструмент |
|---|---|
| Сборка и зависимости | Swift Package Manager; для приложения — проект Xcode |
| Форматирование | `swift format` (входит в Swift 6) |
| Линтер | SwiftLint |
| Типы | компилятор, языковой режим Swift 6, предупреждения как ошибки |
| Сложность | свободного инструмента когнитивной сложности нет; вместо неё — цикломатическая, SwiftLint `cyclomatic_complexity` ≤ 10, и длина функций, `function_body_length` |
| Мёртвый код | Periphery |
| Архитектура: слои, границы, циклы | цели SwiftPM, SwiftLint `custom_rules`; циклы между целями запрещает SwiftPM |
| Тесты | Swift Testing; XCTest для старого кода и UI |
| Покрытие | `swift test --enable-code-coverage` → `llvm-cov export -format=lcov`; в Xcode — `xcodebuild -enableCodeCoverage YES` |
| Тесты на свойства | свободного развивающегося инструмента нет; параметризованные тесты Swift Testing на входах из генератора с фиксированным зерном |
| Мутационные тесты | Muter |
| Уязвимости зависимостей | Dependabot alerts на GitHub |

## Обязательные настройки (раздел 4)

- `Package.swift`: `// swift-tools-version: 6.0` или новее, языковой режим Swift 6 (строгая проверка параллельности).
- Предупреждения как ошибки: в SwiftPM — `swift build -Xswiftc -warnings-as-errors`; в Xcode — `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`.
- Сборка SwiftPM с проверкой явных зависимостей: `swift build --explicit-target-dependency-import-check error`.
- SwiftLint запускай с `--strict`: предупреждения считаются ошибками.
- Причину отключения пиши в той же строке после ` - `: `// swiftlint:disable:next force_cast - причина`.

`.swiftlint.yml`:

```yaml
opt_in_rules:
  - force_unwrapping
  - implicitly_unwrapped_optional
  - superfluous_disable_command
  - blanket_disable_command
cyclomatic_complexity:
  warning: 10
  error: 10
function_body_length:
  warning: 50
  error: 50
```

## Архитектурные правила (раздел 5)

- Каждый слой — отдельная цель SwiftPM (`Domain`, `App`, `Infrastructure`, `UI`). Зависимости целей объявляй явно в `Package.swift`. Циклы между целями SwiftPM запрещает сам.
- Собирай с `--explicit-target-dependency-import-check error`: цель не сможет импортировать то, что не объявила зависимостью.
- Внутреннее закрывай `internal`; общее для целей одного пакета — `package`.
- Запреты внутри цели задай в SwiftLint:

```yaml
custom_rules:
  domain_no_ui_no_io:
    included: "Sources/Domain/.*\\.swift"
    regex: "^import (UIKit|SwiftUI|AppKit|Network|CoreData)"
    message: "Бизнес-логика не импортирует UI, сеть и хранилище"
    severity: error
  domain_is_pure:
    included: "Sources/Domain/.*\\.swift"
    regex: "Date\\(\\)|\\.random\\(|ProcessInfo\\.processInfo\\.environment|URLSession|FileManager"
    message: "Часы, случайные числа, окружение, сеть и файлы бизнес-логика получает параметрами"
    severity: error
  shell_in_wrapper_only:
    # правило 4; путь к модулю-обёртке замени на путь проекта
    excluded: "Sources/Infrastructure/Shell/.*\\.swift"
    regex: "\\bProcess\\(|NSTask|sqlite3_exec"
    message: "Команды оболочки и сырой SQL — только в модуле-обёртке"
    severity: error
```

## Команды проверки (раздел 7)

Цели `Makefile` вызывают `swift format`, `swiftlint --strict`, `swift build`, `swift test`; для проекта Xcode — `xcodebuild build` и `xcodebuild test`.

## CI (раздел 9)

- Версии языка и инструментов бери из `.swift-version` или `.xcode-version`.
- Зависимости ставь строго по файлу блокировки: `swift package resolve` по `Package.resolved`.
- Задачи запускай на macOS с версией Xcode из `.xcode-version`.

## Версии и зависимости (раздел 11)

- Версия языка закреплена: `swift-tools-version` и `.swift-version` или `.xcode-version`.
- `Package.resolved` лежит в git.

## Исходный уровень (раздел 13)

| Инструмент | Способ |
|---|---|
| SwiftLint | `swiftlint lint --write-baseline .swiftlint-baseline.json`, затем `--baseline .swiftlint-baseline.json` |
| Periphery | `periphery scan --write-baseline .periphery-baseline.json`, затем `--baseline .periphery-baseline.json` |
