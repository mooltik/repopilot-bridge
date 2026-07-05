# Example Connection Prompt for PromptQL

RepoPilot Bridge generates a real prompt with the current tunnel URL during startup.

```text
I have started RepoPilot Bridge.

Create or update a custom API integration:

- provider id: repo-tools-<CURRENT_TUNNEL_SUBDOMAIN>
- protocol: api
- base_url: <TUNNEL_URL>
- api_docs_url: <TUNNEL_URL>/openapi.json
- credential header: X-API-Key
- prefix: empty

Do not ask to send the key as a plain message in chat. Use the secure connection card.

The session name in `/session` is only a label for RepoPilot history. Do not begin working based on it. Wait for a separate message with the real task.
```
