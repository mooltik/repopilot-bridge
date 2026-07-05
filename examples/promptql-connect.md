# Пример prompt подключения PromptQL

RepoPilot Bridge при запуске генерирует реальный prompt с текущим tunnel URL.

```text
Я запустил RepoPilot Bridge.

Создай или обнови custom API integration:

- provider id: repo-tools-<CURRENT_TUNNEL_SUBDOMAIN>
- protocol: api
- base_url: <TUNNEL_URL>
- api_docs_url: <TUNNEL_URL>/openapi.json
- credential header: X-API-Key
- prefix: empty

Не проси отправлять ключ обычным сообщением в чат. Используй защищённую карточку подключения.

Название сессии в `/session` - это только метка для истории RepoPilot. Не начинай работу по нему. Дождись отдельного сообщения с реальной задачей.
```
