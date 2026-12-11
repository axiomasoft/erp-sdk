# SP-8 — LLMProvider adapters

Verdict (2026-09-24): **confirmed with mock HTTP**. GigaChat and YandexGPT
adapters build requests for their current documented chat APIs and map a text
reply to the same `LLMResponse`. Both map HTTP failures to stable error codes;
secrets come from constructor injection or environment, never source literals.
No live credentials or requests were used.

The Perplexity gate was run on 2026-09-24 and cross-checked against vendor
docs. The current GigaChat base URL is `api.giga.chat` (changed 2026-07-17),
with OAuth at `ngw.devices.sberbank.ru:9443/api/v2/oauth` and v1 chat at
`/v1/chat/completions`. Yandex AI Studio now documents an OpenAI-compatible
`ai.api.cloud.yandex.net/v1/chat/completions` with `Authorization: Api-Key`
and `OpenAI-Project`; the older `foundationModels/v1/completion` route is a
separate API. The Perplexity response did not establish the new Yandex route;
the vendor's current basic-request guide did. This is an API-path update,
not a change to the SDK's provider boundary.

Sources: [GigaChat auth](https://developers.sber.ru/docs/ru/gigachat/api/reference/rest/gigachat-api),
[GigaChat v1 response](https://developers.sber.ru/docs/ru/gigachat/guides/structured-output),
[Yandex AI Studio basic request](https://aistudio.yandex.ru/en/docs/ai-studio/operations/generation/completions-basic).

From this package directory run `dart pub get --enforce-lockfile`,
`dart analyze --fatal-infos .`, `dart format --output=none --set-exit-if-changed .`,
and `dart test`. The three tests use fake responses and assert both wire formats,
identical normalization, and common error categories. Token caching, streaming,
tool calls, orchestration and live credential validation are outside this PoC.
