# Быстрый старт

## 1. Установка

Откройте PowerShell и выполните:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/Yahor777/repopilot-bridge/v3.8.6/bootstrap.ps1 | iex"
```

Команда скачает RepoPilot Bridge с GitHub, проверит Python, Git, cloudflared, Node.js/npm и Python-зависимости. Если чего-то не хватает, установщик спросит разрешение на установку через `winget`, затем сразу запустит RepoPilot Bridge.

## 2. Запуск

Для следующих запусков:

```powershell
repopilot
```

Альтернативно:

```powershell
powershell -ExecutionPolicy Bypass -File .\start.ps1
```

Для обычной работы выбирайте `Автопилот`.

## 3. Добавление проекта

Выберите `N` и вставьте полный путь к Git-репозиторию. Успешно добавленные проекты сохраняются в:

```text
%APPDATA%\RepoPilotBridge\repos.json
```

## 4. Подключение AI-инструмента

Лаунчер открывает менеджер сессий. Выберите `N`, чтобы создать новую сессию для проекта. После запуска сессия появится в списке; откройте её номером и используйте `C`, `T`, `K`, `P` или `A`, чтобы копировать prompt подключения, шаблон задачи, `X-API-Key`, provider id или всё сразу.

Для второго проекта снова выберите `N` в том же менеджере. Серверы и Cloudflare tunnels запускаются скрыто в фоне, поэтому на экране остаётся один терминал-менеджер.

Вставьте prompt подключения в PromptQL или другой OpenAPI-клиент. Ключ вставляйте только в защищённое поле интеграции.

Название сессии, которое вы вводите в RepoPilot, нужно только для истории. Реальную задачу пишите отдельным сообщением в PromptQL или вставляйте в шаблон задачи перед отправкой.

## 5. Работа

В режиме `Автопилот` агент может читать и изменять файлы, запускать тесты, очищать generated-файлы и делать commit через `/git/commit`.

`git push` всегда заблокирован.

## 6. Проверка

```powershell
powershell -ExecutionPolicy Bypass -File .\doctor.ps1
```

## 7. Чистая переустановка

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/Yahor777/repopilot-bridge/v3.8.6/bootstrap-clean.ps1 | iex"
```
