# RepoPilot Bridge

**RepoPilot Bridge** — локальный защищённый мост между AI coding agent и вашим Git-репозиторием.

Вы запускаете RepoPilot Bridge на своём компьютере, выбираете локальный проект, а ИИ-агент получает HTTP/OpenAPI-доступ только к выбранному репозиторию. Он может читать код, вносить изменения, запускать проверки, смотреть diff, очищать временные файлы и делать commit через безопасный endpoint.

Интерфейс запуска, подсказки, документация и сообщения API ориентированы на русский язык. Технические имена endpoint-ов остаются английскими, чтобы OpenAPI-интеграции работали предсказуемо.

## Возможности

- Подключение локального Git-репозитория к AI coding agent.
- Временный Cloudflare Tunnel для доступа из внешнего AI-инструмента.
- Защита каждого рабочего endpoint-а через `X-API-Key`.
- Режимы `Безопасный просмотр`, `Автопилот` и `Полный режим`.
- Блокировка `.env`, приватных ключей, token/cookie-файлов и выхода за пределы репозитория.
- Блокировка `git push`, изменения remotes и опасных системных команд.
- Безопасный commit только через `/git/commit`.
- Запрет служебных helper-скриптов агента вроде `commit2.py` и `push_and_check.py`.
- Audit logs, task reports и doctor-проверка установки.
- Запоминание ранее добавленных репозиториев.
- Глобальная команда `repopilot` после установки.

## Быстрый старт

Откройте PowerShell и выполните одну команду:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/Yahor777/repopilot-bridge/v3.8.6/bootstrap.ps1 | iex"
```

Эта команда скачает RepoPilot Bridge с GitHub, установит зависимости, создаст глобальную команду `repopilot` и сразу запустит лаунчер.

После установки для следующих запусков достаточно:

```powershell
repopilot
```

Если старое окно PowerShell не видит команду, откройте новое окно или запустите напрямую:

```powershell
powershell -ExecutionPolicy Bypass -File .\start.ps1
```

Для чистой переустановки одной командой:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/Yahor777/repopilot-bridge/v3.8.6/bootstrap-clean.ps1 | iex"
```

Локальный вариант для разработки из папки репозитория:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Start
```

Подробная короткая инструкция: [QUICKSTART.md](QUICKSTART.md).

## Режимы

### Безопасный просмотр

Только чтение. Агент может изучать структуру проекта и файлы, но не может писать файлы или запускать команды.

### Автопилот

Рекомендуемый режим для обычной разработки. RepoPilot создаёт ветку `promptql/*`, агент может менять файлы, запускать dev-команды и делать commit через `/git/commit`.

`git push` всегда заблокирован.

### Полный режим

Расширенный режим внутри выбранного репозитория. Он полезен для сложных задач, но требует понимания рисков: build/test-скрипты проекта всё равно могут выполнять произвольный код.

## Как подключить AI-инструмент

После запуска RepoPilot открывает менеджер сессий. В нём можно создать новую сессию (`N`), открыть существующую сессию номером, копировать данные подключения (`C`, `T`, `K`, `P`, `A`), смотреть логи (`L`) и останавливать выбранную сессию (`S`).

Для каждой сессии RepoPilot показывает:

- URL туннеля;
- `X-API-Key`;
- prompt подключения;
- шаблон задачи.

Сервер RepoPilot и Cloudflare tunnel запускаются скрыто в фоне. Если выйти из менеджера через `Q`, сессии продолжат работать; повторный запуск `repopilot` снова откроет менеджер.

Название, которое вы вводите в RepoPilot при старте, - это только название сессии для истории и возврата к запуску. Настоящее ТЗ пишите отдельным сообщением в PromptQL или вставляйте в шаблон задачи перед отправкой AI.

В PromptQL или другом OpenAPI-клиенте используйте:

- `base_url`: URL туннеля;
- `api_docs_url`: `<URL туннеля>/openapi.json`;
- auth header: `X-API-Key`;
- значение ключа вставляйте только в защищённое поле интеграции, не обычным сообщением в чат.

## Проверка установки

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1
```

Для автоматического запуска без ожидания Enter:

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1 -NoPause
```

## Где хранятся данные

- Список проектов: `%APPDATA%\RepoPilotBridge\repos.json`
- Runtime, virtualenv, логи и установленная копия приложения: `%LOCALAPPDATA%\RepoPilotBridge`
- Отчёты doctor: `%LOCALAPPDATA%\RepoPilotBridge\doctor`

## Документация

- [QUICKSTART.md](QUICKSTART.md) — короткий запуск.
- [SECURITY.md](SECURITY.md) — модель безопасности и ограничения.
- [TROUBLESHOOTING.md](TROUBLESHOOTING.md) — частые ошибки.
- [CONTRIBUTING.md](CONTRIBUTING.md) — как развивать проект.
- [CHANGELOG.md](CHANGELOG.md) — история заметных изменений.

## Лицензия

См. [LICENSE](LICENSE).
