# Стандарт качества кода: Python

Редакция от 13.11.2026.

Часть стандарта для проектов на Python. Общая часть — `docs/code-quality.md`; в скобках у заголовков — номера её разделов.

## Инструменты (раздел 3)

| Задача | Инструмент |
|---|---|
| Менеджер пакетов | uv |
| Форматирование | `ruff format` |
| Линтер | Ruff |
| Типы | basedpyright |
| Когнитивная сложность | `complexipy` |
| Мёртвый код | vulture |
| Архитектура: слои, границы, циклы | import-linter |
| Тесты | pytest |
| Покрытие | `pytest-cov`, отчёт Cobertura |
| Тесты на свойства | Hypothesis |
| Мутационные тесты | mutmut |
| Сеть в тестах | `pytest-socket` |
| Уязвимости зависимостей | `uv audit --locked --no-dev` (uv 0.10.12 или новее) |

## Обязательные настройки (раздел 4)

`pyproject.toml`:

- Ruff, правила: `E`, `W`, `F`, `I`, `B`, `S`, `UP`, `C4`, `SIM`, `RUF`, `ERA` (закомментированный код, раздел 14); для Django добавь `DJ`.
- `requires-python` в `pyproject.toml` обязателен, например `">=3.12"`. `target-version` Ruff не задавай: он возьмёт его отсюда.
- Правило 4: Ruff `S102`, `S307` (`exec`, `eval`), `S602`–`S607` (команды оболочки), `S608` (SQL из строк) уже входят в `S`. В модуле-обёртке разреши их через `per-file-ignores` с комментарием-причиной.
- В тестах разреши `S101`.
- basedpyright, `typeCheckingMode = "strict"`; в проекте на Django — `"recommended"`: заглушки типов Django неполны, и строгий режим даёт много ложных ошибок.
- Причину отключения пиши в той же строке после кодов: `# noqa: S603 запускаем свою утилиту`, `# type: ignore[attr-defined]  # причина`.
- Точная версия Python для разработки и CI — в `.python-version`; `requires-python` задаёт допустимый диапазон.
- `whitelist.py` vulture исключи из Ruff (`extend-exclude`) и basedpyright (`exclude`): в нём нарочно неиспользуемые имена.
- Покрытие с ветвлениями: `branch = true`.
- Когнитивная сложность: `[tool.complexipy] max-complexity-allowed = 15`.
- Интеграционные тесты помечай `@pytest.mark.integration`, метку объяви в `[tool.pytest.ini_options] markers`.
- mutmut: `[tool.mutmut] source_paths` — папки бизнес-логики.

## Архитектурные правила (раздел 5)

В проекте на Django роль бизнес-логики играет слой сервисов и расчётов: он не импортирует вьюхи, сериализаторы, `rest_framework` и HTTP-клиенты. Модели Django ему разрешены.

import-linter, раздел в `pyproject.toml`. Имена пакетов замени на имена проекта:

```toml
[tool.importlinter]
root_package = "myapp"
include_external_packages = true

[[tool.importlinter.contracts]]
name = "Слои"
type = "layers"
layers = ["myapp.web", "myapp.services", "myapp.domain"]

[[tool.importlinter.contracts]]
name = "Бизнес-логика без инфраструктуры"
type = "forbidden"
source_modules = ["myapp.domain"]
forbidden_modules = ["myapp.infra", "requests", "httpx", "sqlalchemy"]

[[tool.importlinter.contracts]]
name = "Независимые модули"
type = "independence"
modules = ["myapp.orders", "myapp.stock"]

[[tool.importlinter.contracts]]
name = "Нет циклов между модулями"
type = "acyclic_siblings"
ancestors = ["myapp"]

[[tool.importlinter.contracts]]
name = "Только открытая часть модуля orders"
type = "protected"
protected_modules = ["myapp.orders.*"]
allowed_importers = ["myapp.orders"]
```

Запуск: `lint-imports`.

Договорённость `protected` заводи отдельно на каждый модуль с открытой частью: список `allowed_importers` в ней общий для всех `protected_modules`. Для `acyclic_siblings` и `protected` нужен import-linter 2.6 или новее.

Правило 5 проверяет готовый скрипт `scripts/check-pure.py`: он разбирает файлы бизнес-логики через `ast` и ищет часы, случайные числа, переменные окружения и работу с файлами. Запуск в `make check`: `python3 scripts/check-pure.py myapp/domain`.

## Тесты (раздел 6)

- Выход в сеть закрывает `pytest-socket`: быстрые тесты — `--disable-socket --allow-unix-socket`, интеграционные — `--allow-hosts=127.0.0.1,::1,localhost`.

## CI (раздел 9)

- Версии языка и инструментов бери из `.python-version`.
- Зависимости ставь строго по файлу блокировки: `uv sync --locked`. Если `uv.lock` расходится с `pyproject.toml`, команда падает.
- Для Django проверяй, что миграции не забыты: `manage.py makemigrations --check --dry-run`.

## Версии и зависимости (раздел 11)

- Версия языка закреплена: `.python-version`; диапазон — `requires-python`.
- В `pyproject.toml` — только прямые зависимости. У ограничения версии сверху — комментарий: почему и когда снять.

## Исходный уровень (раздел 13)

| Инструмент | Способ |
|---|---|
| Ruff 0.14.5 или новее | `ruff check --add-noqa="долг"` (только со знаком `=`) |
| basedpyright | `basedpyright --writebaseline`, файл `.basedpyright/baseline.json` |
| import-linter | `ignore_imports` в договорённости, у каждой строки — комментарий «долг» |
| vulture | `vulture myapp --make-whitelist > whitelist.py` |
