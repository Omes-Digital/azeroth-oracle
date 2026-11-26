# Preflight 05: OpenRouter API details

Checked 2026-11-23. Primary sources only: openrouter.ai/docs (Markdown pages, fetched with curl) and
https://openrouter.ai/api/v1/models plus `/api/v1/models/<slug>/endpoints` (both unauthenticated).
No authenticated call was made (no `OPENROUTER_API_KEY`). Cached raw files: `.cache/openrouter/`
(`models.json`, `ep-sonnet.json`, `pages/*.md`). "Doc:" quotes below are verbatim from those pages.

## 1. Model identifiers (CONFIRMED, models JSON, 477 models, fetched this run)

Both exist. Use:

- Sonnet: **`anthropic/claude-sonnet-5.5`** (canonical_slug `anthropic/claude-sonnet-5.5-20260928`)
- Haiku: **`anthropic/claude-haiku-5.5`** (canonical_slug `anthropic/claude-haiku-5.5-20261007`)

Both: context 1,000,000, `top_provider.max_completion_tokens` 128000, `is_moderated: true`,
modality `text+image+file->text`, endpoints chat/completions, completions, messages, responses.

Pricing (USD per token, strings in JSON):

| id | prompt | completion | cache read | cache write 5m | cache write 1h |
|---|---|---|---|---|---|
| claude-sonnet-5.5 | 0.000002 | 0.00001 | 0.0000001 | 0.0000025 | 0.000004 |
| claude-haiku-5.5 | 0.0000001 | 0.0000005 | 0.00000001 | 0.000000125 | 0.0000002 |

Haiku 5.5 has a `pricing.overrides` tier: for `min_prompt_tokens: 100000` prompt 0.0000005,
completion 0.0000025, cache read 0.00000005, write 0.000000625, write-1h 0.000001. Sonnet 5.5 has no
override in the JSON. `web_search` is 0.01 per call on both (not used by us).

supported_parameters, Sonnet 5.5 and Haiku 5.5 (identical):
`include_reasoning, max_completion_tokens, max_tokens, reasoning, reasoning_effort, response_format,
stop, structured_outputs, tool_choice, tools, verbosity`. Note: **no `temperature`, `top_p`, `top_k`,
and `parallel_tool_calls` is not listed** (see section 2).

Reasoning block in the JSON: Sonnet 5.5 `mandatory: true`, supported_efforts max/xhigh/high/medium/low,
`default_effort: "high"`. Haiku 5.5 `mandatory: false`, efforts adds `none`, `default_effort: "medium"`.
Consequence: Sonnet 5.5 always reasons (billed as completion tokens) unless the request changes effort,
so set `reasoning.effort` low/medium and a generous `max_tokens`, and budget for reasoning cost.

Every `anthropic/claude-*` id listed (name | context | prompt / completion / cache read / cache write
USD per token | supported_parameters):

```
anthropic/claude-fable-5            | Claude Fable 5            | 1000000 | 1e-05 / 5e-05 / 1e-06 / 1.25e-05 | include_reasoning,max_completion_tokens,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,tool_choice,tools,verbosity
anthropic/claude-fable-5:batch      | Claude Fable 5 (batch)    | 1000000 | 5e-06 / 2.5e-05 / 5e-07 / 6.25e-06 | (as above minus max_completion_tokens)
anthropic/claude-fable-5.1          | Claude Fable 5.1          | 1000000 | 1e-05 / 5e-05 / 2.5e-07 / 1.25e-05 | (same as fable-5)
anthropic/claude-fable-5.1:batch    | Claude Fable 5.1 (batch)  | 1000000 | 5e-06 / 2.5e-05 / 1.25e-07 / 6.25e-06 | (batch set)
anthropic/claude-fable-5.2          | Claude Fable 5.2          | 1000000 | 8e-06 / 4e-05 / 2e-07 / 1e-05 | (same as fable-5)
anthropic/claude-fable-5.2:batch    | Claude Fable 5.2 (batch)  | 1000000 | 4e-06 / 2e-05 / 1e-07 / 5e-06 | (batch set)
anthropic/claude-haiku-4.5          | Claude Haiku 4.5          | 200000  | 1e-06 / 5e-06 / 1e-07 / 1.25e-06 | include_reasoning,max_completion_tokens,max_tokens,reasoning,response_format,stop,structured_outputs,temperature,tool_choice,tools,top_k,top_p
anthropic/claude-haiku-4.5:batch    | Claude Haiku 4.5 (batch)  | 200000  | 5e-07 / 2.5e-06 / 5e-08 / 6.25e-07 | include_reasoning,max_tokens,reasoning,response_format,stop,structured_outputs,temperature,tool_choice,tools,top_k,top_p
anthropic/claude-haiku-5.5          | Claude Haiku 5.5          | 1000000 | 1e-07 / 5e-07 / 1e-08 / 1.25e-07 | include_reasoning,max_completion_tokens,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,tool_choice,tools,verbosity
anthropic/claude-haiku-5.5:batch    | Claude Haiku 5.5 (batch)  | 1000000 | 5e-08 / 2.5e-07 / 5e-09 / 6.25e-08 | include_reasoning,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,tool_choice,tools,verbosity
anthropic/claude-opus-4.1           | Claude Opus 4.1           | 200000  | 1.5e-05 / 7.5e-05 / 1.5e-06 / 1.875e-05 | include_reasoning,max_tokens,reasoning,stop,temperature,tool_choice,tools,top_k,top_p
anthropic/claude-opus-4.1:batch     | Claude Opus 4.1 (batch)   | 200000  | 7.5e-06 / 3.75e-05 / 7.5e-07 / 9.375e-06 | ...
anthropic/claude-opus-4.5           | Claude Opus 4.5           | 200000  | 5e-06 / 2.5e-05 / 5e-07 / 6.25e-06 | include_reasoning,max_completion_tokens,max_tokens,reasoning,response_format,stop,structured_outputs,temperature,tool_choice,tools,top_k,verbosity
anthropic/claude-opus-4.5:batch     | Claude Opus 4.5 (batch)   | 200000  | 2.5e-06 / 1.25e-05 / 2.5e-07 / 3.125e-06 | ...
anthropic/claude-opus-4.6           | Claude Opus 4.6           | 1000000 | 5e-06 / 2.5e-05 / 5e-07 / 6.25e-06 | include_reasoning,max_completion_tokens,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,temperature,tool_choice,tools,top_k,top_p,verbosity
anthropic/claude-opus-4.6:batch     | Claude Opus 4.6 (batch)   | 1000000 | 2.5e-06 / 1.25e-05 / 2.5e-07 / 3.125e-06 | ...
anthropic/claude-opus-4.7           | Claude Opus 4.7           | 1000000 | 5e-06 / 2.5e-05 / 5e-07 / 6.25e-06 | include_reasoning,max_completion_tokens,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,tool_choice,tools,verbosity
anthropic/claude-opus-4.7:batch     | Claude Opus 4.7 (batch)   | 1000000 | 2.5e-06 / 1.25e-05 / 2.5e-07 / 3.125e-06 | ...
anthropic/claude-opus-4.8           | Claude Opus 4.8           | 1000000 | 5e-06 / 2.5e-05 / 5e-07 / 6.25e-06 | (same as 4.7)
anthropic/claude-opus-4.8:batch     | Claude Opus 4.8 (batch)   | 1000000 | 2.5e-06 / 1.25e-05 / 2.5e-07 / 3.125e-06 | ...
anthropic/claude-opus-5             | Claude Opus 5             | 1000000 | 5e-06 / 2.5e-05 / 5e-07 / 6.25e-06 | (same as 4.7)
anthropic/claude-opus-5:batch       | Claude Opus 5 (batch)     | 1000000 | 2.5e-06 / 1.25e-05 / 2.5e-07 / 3.125e-06 | ...
anthropic/claude-opus-5.5           | Claude Opus 5.5           | 1000000 | 4e-06 / 2e-05 / 2e-07 / 5e-06 | (same as 4.7)
anthropic/claude-opus-5.5:batch     | Claude Opus 5.5 (batch)   | 1000000 | 2e-06 / 1e-05 / 1e-07 / 2.5e-06 | ...
anthropic/claude-sonnet-4.5         | Claude Sonnet 4.5         | 1000000 | 3e-06 / 1.5e-05 / 3e-07 / 3.75e-06 | include_reasoning,max_completion_tokens,max_tokens,reasoning,response_format,stop,structured_outputs,temperature,tool_choice,tools,top_k,top_p
anthropic/claude-sonnet-4.5:batch   | Claude Sonnet 4.5 (batch) | 1000000 | 1.5e-06 / 7.5e-06 / 1.5e-07 / 1.875e-06 | ...
anthropic/claude-sonnet-4.6         | Claude Sonnet 4.6         | 1000000 | 3e-06 / 1.5e-05 / 3e-07 / 3.75e-06 | ...+reasoning_effort,verbosity
anthropic/claude-sonnet-4.6:batch   | Claude Sonnet 4.6 (batch) | 1000000 | 1.5e-06 / 7.5e-06 / 1.5e-07 / 1.875e-06 | ...
anthropic/claude-sonnet-5           | Claude Sonnet 5           | 1000000 | 2e-06 / 1e-05 / 2e-07 / 2.5e-06 | include_reasoning,max_completion_tokens,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,tool_choice,tools,verbosity
anthropic/claude-sonnet-5:batch     | Claude Sonnet 5 (batch)   | 1000000 | 1e-06 / 5e-06 / 1e-07 / 1.25e-06 | ...
anthropic/claude-sonnet-5.5         | Claude Sonnet 5.5         | 1000000 | 2e-06 / 1e-05 / 1e-07 / 2.5e-06 | include_reasoning,max_completion_tokens,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,tool_choice,tools,verbosity
anthropic/claude-sonnet-5.5:batch   | Claude Sonnet 5.5 (batch) | 1000000 | 1e-06 / 5e-06 / 5e-08 / 1.25e-06 | include_reasoning,max_tokens,reasoning,reasoning_effort,response_format,stop,structured_outputs,tool_choice,tools,verbosity
```

(`...` rows share the neighbouring row's list; the full list per id is in `.cache/openrouter/models.json`.)
Do not use the `:batch` variants (asynchronous batches). No "Claude Haiku 5" non-.5 entry exists.

Provider endpoints for `anthropic/claude-sonnet-5.5` (`/models/anthropic/claude-sonnet-5.5-20260928/endpoints`):
Google Vertex (`google-vertex/global`), Amazon Bedrock (`amazon-bedrock`), Azure (`azure/global`),
Claude Platform on AWS (`claude-on-aws`), and Anthropic (tag `anthropic`). Same pricing on all five.
The `anthropic` endpoint: supported_parameters `reasoning, include_reasoning, max_tokens, stop, tools,
tool_choice, structured_outputs, response_format, verbosity, reasoning_effort`; `supports_tool_choice`
= `{none: true, auto: true, required: false, function: false}`; `supports_implicit_caching: false`.
Implication: on the Anthropic endpoint, forcing a specific function (`tool_choice` object) and
`tool_choice: "required"` are reported as NOT supported; use `"auto"` or `"none"`. (Did not test live.)

## 2. Tool calling, Chat Completions (CONFIRMED from docs)

Source: https://openrouter.ai/docs/guides/features/tool-calling.md

Request: `tools` array of `{type:"function", function:{name, description, parameters(JSON Schema)}}`.
Doc: "On both APIs, the `tools` parameter must be included in every request (Steps 1 and 3) so the
router can validate the tool schema on each call." So resend `tools` on every turn of the loop.

Assistant tool-call message and the reply (doc example, Step 3):

```json
{"role":"assistant","content":null,"tool_calls":[{"id":"call_abc123","type":"function",
  "function":{"name":"search_gutenberg_books","arguments":"{\"search_terms\": [\"James\", \"Joyce\"]}"}}]}
{"role":"tool","tool_call_id":"call_abc123","content":"[{\"id\": 4300, \"title\": \"Ulysses\"}]"}
```

`arguments` is a JSON-encoded string; tool `content` is a string.

`tool_choice` (doc): `"auto"` (default), `"none"`, or Chat Completions forced form
`{"type":"function","function":{"name":"search_database"}}` (Responses API form puts `name` at top level).
But see section 1: the Anthropic endpoint reports forced function and `"required"` unsupported.

`parallel_tool_calls`: doc: "(default is true for most models) ... When `parallel_tool_calls` is `false`,
the model will only request one tool call at a time". Chat schema has `parallel_tool_calls: boolean|null`
("Whether to enable parallel function calling during tool use"). CAVEAT: it is NOT in Sonnet/Haiku 5.5
`supported_parameters` (not in the anthropic endpoint list either). So the companion must handle several
`tool_calls` in one assistant message (answer every `tool_call_id`) and not rely on the flag. Unverified
whether OpenRouter drops or maps the flag for Anthropic; treat as best-effort.

Reasoning continuity (Anthropic-specific caveat, doc https://openrouter.ai/docs/guides/best-practices/reasoning-tokens.md,
"Preserving Reasoning"): "Preserving reasoning blocks is useful specifically for tool calling ... When
providing reasoning_details blocks, the entire sequence of consecutive reasoning blocks must match the
outputs generated by the model during the original request; you cannot rearrange or modify the sequence
of these blocks." On Chat Completions: send the assistant message back unmodified, including
`reasoning_details` (non-streaming location: `choices[].message.reasoning_details`). The doc Go and
bash examples do `messages = append(messages, msg)` with the full assistant message. Since Sonnet 5.5
reasoning is mandatory, the loop must append the whole assistant message object as returned, not a rebuilt
`{role, content, tool_calls}`.

Minimal multi-turn loop (shape; model/limits are ours):

```python
import os, json, requests
URL = "https://openrouter.ai/api/v1/chat/completions"
H = {"Authorization": f"Bearer {os.environ['OPENROUTER_API_KEY']}", "Content-Type": "application/json"}
tools = [{"type":"function","function":{"name":"get_item","description":"Look up an item",
          "parameters":{"type":"object","properties":{"id":{"type":"integer"}},"required":["id"]}}}]
messages = [{"role":"system","content":"..."},{"role":"user","content":"What is item 19019?"}]
for _ in range(6):                                   # hard cap on rounds
    r = requests.post(URL, headers=H, json={
        "model":"anthropic/claude-sonnet-5.5", "messages":messages, "tools":tools,
        "tool_choice":"auto", "max_tokens":4000, "reasoning":{"effort":"low"},
        "provider":{"only":["anthropic"],"allow_fallbacks":False,"data_collection":"deny"}})
    r.raise_for_status(); body = r.json(); ledger_add(body["usage"]["cost"])   # every round costs
    msg = body["choices"][0]["message"]
    messages.append(msg)                              # whole message, incl. reasoning_details
    calls = msg.get("tool_calls") or []
    if not calls: break                               # final answer in msg["content"]
    for c in calls:
        out = run_tool(c["function"]["name"], json.loads(c["function"]["arguments"]))
        messages.append({"role":"tool","tool_call_id":c["id"],"content":json.dumps(out)})
```

## 3. Prompt caching for Anthropic (CONFIRMED from docs)

Source: https://openrouter.ai/docs/guides/best-practices/prompt-caching.md ("Anthropic Claude" section).

- Two ways. Doc: "**Automatic caching**: Add a single `cache_control` field at the top level of your
  request. The system automatically applies the cache breakpoint to the last cacheable block and advances
  it forward as conversations grow." and "**Explicit cache breakpoints**: Place `cache_control` directly on
  individual content blocks ... There is a limit of four explicit breakpoints."
- Top-level automatic form (doc example): `"cache_control": { "type": "ephemeral" }` beside `model`/`messages`.
  Supported on "the Anthropic, Google Vertex AI, Azure, and Amazon Bedrock providers, as well as Claude
  Platform on AWS". Explicit per-block form: content part `{"type":"text","text":"...","cache_control":{"type":"ephemeral"}}`.
  The Chat schema also allows `cache_control` on tool definitions.
- TTL: doc: "By default, the cache expires after 5 minutes, but you can extend this to 1 hour by specifying
  `"ttl": "1h"`" (`{"type":"ephemeral","ttl":"1h"}`).
- Minimum cacheable prompt (doc): **512 tokens** for "Claude Sonnet 5.5 ... Claude Haiku 5.5" (also Opus 5/5.5,
  Fable 5/5.1); 1,024 for Sonnet 5 and Sonnet 4.5/4.6; "Prompts shorter than these minimums will not be cached."
  (Fable 5.2 is not named in that list; irrelevant to us.)
- Pricing (doc): "Cache writes (5-minute TTL): 1.25x ... Cache writes (1-hour TTL): 2x ... Cache reads: 0.1x the
  price of the original input pricing". Matches the model JSON (Sonnet 5.5: 0.0000025 write, 0.000004 1h
  write, 0.0000001 read).
- Reporting: `usage.prompt_tokens_details.cached_tokens` = tokens READ from cache; `cache_write_tokens` =
  tokens WRITTEN (doc: "only returned for models with explicit caching and cache write pricing"). Doc also
  mentions `cache_discount` in the response body: "Some providers, like Anthropic, will have a negative discount
  on cache writes, but a positive discount ... on cache reads." (The Chat usage schema shows `cost`,
  `cost_details`, `prompt_tokens_details`; `cache_discount` is documented on the generation endpoint.)
- Sticky routing (doc): after a cached request, later requests go to the same provider; "not used when you
  specify a manual provider order via `provider.order`"; sessions expire after 60 minutes; optional `session_id`
  makes stickiness start from the first request. With `provider.only:["anthropic"]` there is only one
  provider so cache locality is fine.
- Sonnet 5.5 note: the Anthropic endpoint reports `supports_implicit_caching: false`, so caching only happens
  if we send `cache_control`. Put the static system prompt and tool definitions first; the per-question
  snapshot after them.

## 4. Usage and cost reporting (CONFIRMED from docs)

Source: https://openrouter.ai/docs/cookbook/administration/usage-accounting.md
- Doc: "On Chat Completions, the `usage: { include: true }` and `stream_options: { include_usage: true }`
  parameters are deprecated and have no effect. ... Full usage details are always included automatically in
  every response on both APIs." **No request flag needed.** Non-streaming: usage is in the response body.
- Chat Completions `usage` fields (schema, `ChatUsage`, create-a-chat-completion.md): `prompt_tokens`,
  `completion_tokens`, `total_tokens`, `cost` (number|null, "Cost of the completion"), `cost_details`
  (`upstream_inference_prompt_cost`, `upstream_inference_completions_cost`, `upstream_inference_cost`
  nullable, optional `server_tool_cost`), `is_byok`, `prompt_tokens_details`
  (`cached_tokens`, `cache_write_tokens`, `audio_tokens`), `completion_tokens_details.reasoning_tokens`.
- Doc: "`cost`: The total amount charged to your account"; doc calls the unit "credits"
  ("Cost in credits"). Doc: "`upstream_inference_cost` ... is only available for BYOK requests. For all other
  requests it will be 0 or null." So **use `usage.cost`**, not `cost_details`.
- Currency: the usage page says only "credits". The same API states USD elsewhere: key budgets are
  `limit_usd`/`spend_usd`/`remaining_usd`; generation `total_cost` "Total cost of the generation in USD";
  capping page: "`limit`: the cap in USD". So treat `usage.cost` as USD (1 credit = 1 USD is inferred from
  those, not stated in one sentence). The companion's EUR cap needs a configurable USD-to-EUR rate
  (suggest `usd_to_eur` in the config file, and also store the raw USD cost in the ledger). OpenRouter
  provides no EUR figure.
- Alternative: `GET https://openrouter.ai/api/v1/generation?id=gen-...` (id pattern `^gen-[0-9A-Za-z-]+$`, the
  response `id`). Returns `total_cost` (USD), `tokens_prompt`, `native_tokens_cached`,
  `native_tokens_reasoning`, `cache_discount`, etc. Doc says to use it for async/historical audit; it needs a
  key. May lag the response, so use the inline `usage.cost` as the ledger source, generation endpoint only as
  a cross-check.
- Missing cost: schema allows `cost: null`. The ledger must treat null/absent cost as an error, not 0; fall
  back to computing from tokens x the model JSON prices (including reasoning tokens inside
  `completion_tokens`) and flag the row as estimated.
- Reasoning tokens are billed as completion tokens (doc, reasoning page: "the reasoning tokens are still
  billed").

## 5. Headers and provider routing (CONFIRMED from docs)

- `Authorization: Bearer <OPENROUTER_API_KEY>` and `Content-Type: application/json`.
- Optional attribution headers, https://openrouter.ai/docs/app-attribution.md: `HTTP-Referer` ("required for
  app attribution"; without it "no app page will be created"), `X-OpenRouter-Title` (new name; doc: "`X-Title`
  is still supported for backwards compatibility"), `X-OpenRouter-Categories`, `X-OpenRouter-App-Visibility:
  hidden`. Requests work without any of them. Recommend sending `X-OpenRouter-Title: Azeroth Oracle` only;
  skip HTTP-Referer (nothing to attribute, avoids leaking a URL).
- `provider` object (https://openrouter.ai/docs/guides/routing/provider-selection.md): `order` (string[]),
  `allow_fallbacks` (default true), `require_parameters` (default false), `data_collection` ("allow"|"deny",
  default "allow"), `zdr` (boolean), `only` (string[]), `ignore`, `sort`, `max_price`, etc.
  - Doc: `deny`: "use only providers which do not collect user data". `zdr: true`: "only be routed to ZDR
    endpoints", Safety Retention endpoints also eligible unless settings say ZDR only. Doc: the per-request
    `zdr` is an OR with account-wide settings; it cannot loosen them.
  - To keep traffic with Anthropic only, use `"provider": {"only": ["anthropic"], "allow_fallbacks": false,
    "data_collection": "deny"}` (add `"zdr": true` if wanted). The slug is the endpoint `tag` `anthropic`
    from the endpoints JSON (confirmed); the Bedrock/Vertex/Azure/AWS endpoints also serve the same model, so
    without `only`/`order` a request may land on any of five providers. Alternative `order:["anthropic"]` +
    `allow_fallbacks:false` is equivalent for routing but disables sticky routing (not an issue with one provider).
  - NOT tested live whether `data_collection:"deny"` or `zdr:true` still leaves the `anthropic` endpoint
    eligible for this model. If the Anthropic endpoint were excluded the call would fail with 404/503 ("no
    available model provider"); the live test should try both and report. Also the privacy page
    (https://openrouter.ai/settings/privacy) account settings can interact; not readable without login.
  - `require_parameters: true` is useful so a provider that ignores `tools` is never chosen; fine with a single
    provider.

## 6. Errors, parameters, key endpoint (CONFIRMED from docs)

Error body (https://openrouter.ai/docs/api_reference/errors-and-debugging.md):
`{"error":{"code":<int>,"message":"...","metadata":{...}}}`; HTTP status equals `error.code` for request errors.
Doc: "Errors during generation can still appear in the body of a 200 response", so check `body.error` and
`choices[].finish_reason` (and `choices[].error`) even on HTTP 200.

Codes (doc): 400 bad request; 401 invalid credentials; **402** "Your account or API key has insufficient
credits"; 403 "Forbidden (insufficient permissions, guardrail block, or moderation flag)"; 408 timeout;
**429** rate limited; 502 model down/invalid response; 503 no provider meets routing requirements.
- 402 variants (limits.md): `metadata.limit_source` is `openrouter_in_flight_budget` (transient, honor
  `Retry-After`), `openrouter_key_limit` (key cap exhausted), or `openrouter_credits` (balance, or single
  request too large; `reason: weight_exceeds_budget`). The in-flight estimate uses input tokens plus
  `max_tokens`, so a large `max_tokens` can cause 402 on a small balance.
- 403 budget exhausted (key limit, guardrail or workspace budget): "Budget limit exceeded ..." with
  `metadata.limit_source` (`openrouter_key_limit` etc.), `limit_usd`, `spend_usd`, `resets_at`. The capping
  page says an exhausted key limit gives "`403 Forbidden` and a `Key limit exceeded` message". Note the
  docs show both 402 and 403 for a key limit (402 list in limits.md; 403 in errors and capping pages);
  the client should treat both 402 and 403 as "stop, do not retry".
- Moderation: 403 with `error.metadata` `{reasons: string[], flagged_input: string (<=100 chars),
  provider_name: string}`. Typed `error.metadata.error_type` values include `payment_required`(402),
  `rate_limit_exceeded`(429), `permission_denied`(403), `content_policy_violation`/`refusal`(403),
  `context_length_exceeded`(400), `max_tokens_exceeded`(400).
- `Retry-After` header on 429, 503 and some 402.
- No content: doc: a reasoning model that spends all of `max_tokens` on reasoning returns "a `200` with
  `finish_reason: "length"`, empty `content`" and is still billed. Mandatory reasoning on Sonnet 5.5 makes
  this a real risk: set `max_tokens` well above the answer size, keep `reasoning.effort` low, and check
  `finish_reason`.
- Parameter names: Chat schema has `max_tokens` ("deprecated, use max_completion_tokens. Note: some
  providers enforce a minimum of 16.") and `max_completion_tokens`. The Anthropic endpoint's own
  supported_parameters lists `max_tokens` only, while Azure lists both, so **send `max_tokens`** (both
  work per schema; `max_tokens` is the safe, universally listed name).
- Non-streaming is the default (`stream` omitted/false); usage is in the body. Streaming not needed.
- Reasoning on Sonnet 5.x (Opus 5 migration page, https://openrouter.ai/docs/cookbook/evaluate-and-optimize/model-migrations/opus-5.md):
  "Like Sonnet 5, Opus 5 supports only adaptive thinking: token budgets (`reasoning.max_tokens` ...) are
  ignored." Applies by that text to Sonnet 5; assumed (UNVERIFIED) for Sonnet 5.5, so control reasoning with
  `reasoning.effort`, not a token budget. Disabling reasoning (`reasoning.enabled:false`) is documented for
  Opus 5 only at effort high or lower; the models JSON marks Sonnet 5.5 reasoning `mandatory: true`, so
  do not rely on disabling it.

Key info endpoint (https://openrouter.ai/docs/api/api-reference/api-keys/get-current-api-key.md and
limits.md): **`GET https://openrouter.ai/api/v1/key`** with Bearer key (not `/auth/key`). Response `data`:
`label`, `limit` (number|null, key's credit cap), `limit_reset` ("daily"|"weekly"|"monthly"|null),
`limit_remaining`, `include_byok_in_limit`, `usage` (all time, credits), `usage_daily`, `usage_weekly`,
`usage_monthly` (current UTC month), `byok_usage*`, `is_free_tier`, `expires_at`, `budgets[]`,
`effective_budget`, `rate_limit` (deprecated, ignore). Usable to cross-check the ledger: delta of
`data.usage` across one call ~= that call's `usage.cost` (UTC month boundary matters; `usage_monthly` is
UTC calendar month, ours may differ). Fields may lag; allow tolerance. Not run (no key).

## 7. Per-key spending limit (CONFIRMED from docs, not exercised)

Yes. Per-key credit limit: fields `limit` (USD), `limit_reset` (`daily`/`weekly`/`monthly`, resets "at midnight
UTC"; unset = lifetime cap), `include_byok_in_limit` (capping page, https://openrouter.ai/docs/guides/best-practices/capping-shared-agent-keys.md:
"Unlike the workspace budget ... the key credit limit and its BYOK toggle ... are available on every plan").
Set in the dashboard ("Key limit" in the key dialog) or via `PATCH /api/v1/keys/{key_hash}` with a management
key: `{"limit": 200, "limit_reset": "monthly", "include_byok_in_limit": true}`. When reached, requests on
that key fail ("403 Forbidden ... Key limit exceeded" per that page; 402 `openrouter_key_limit` per
limits.md). The limit is in USD, so set it just above the EUR cap converted at a conservative rate. This is
a second line of defence; the local ledger remains the first. Recommend the player create a dedicated key for the
companion with e.g. monthly limit and `limit_reset: monthly`. Note the limit is the UTC calendar month and
the key's `limit` is USD, so it will not line up exactly with a EUR cap.

## Implementation notes for the companion

1. Config file holds: `sonnet_model="anthropic/claude-sonnet-5.5"`, `haiku_model="anthropic/claude-haiku-5.5"`,
   `usd_to_eur`, monthly cap EUR, `max_tokens`, `reasoning_effort`, provider block.
2. Ledger: record `usage.cost` (USD) + tokens + `id` (`gen-...`) per HTTP response, including every tool-loop
   round and failed-but-billed responses. Convert to EUR with the configured rate at read time. Refuse before
   the call if the month total >= cap (also account for a worst-case cost of the next call).
3. Send `max_tokens` and `reasoning:{effort:...}`; resend `tools` each round; append full assistant messages.
4. Handle multiple `tool_calls` per message; do not depend on `parallel_tool_calls`.
5. Treat 402 and 403 (and `finish_reason: "length"` with empty content) as distinct, non-retryable outcomes;
   retry 429/503/502 with `Retry-After`.

## Could not verify

- No live call, so none of the following were exercised: response shape for Sonnet 5.5 with tools, whether
  `usage.cost` is populated on the `anthropic` provider route, whether `parallel_tool_calls` is accepted or
  silently dropped for this model, whether `tool_choice` object/"required" errors on the Anthropic endpoint
  (the endpoints JSON says unsupported), whether `data_collection:"deny"`/`zdr:true` keeps the Anthropic
  endpoint eligible, `GET /api/v1/key` real field values, cache hit behaviour and the `cache_write_tokens`
  value for a 512+ token prefix.
- "1 credit = 1 USD" is inferred from USD-labelled fields, not stated in a single sentence in the usage docs.
- Whether Sonnet 5.5 ignores `reasoning.max_tokens` (documented for Opus 5/Sonnet 5, not for 5.5).
- Anthropic's own platform docs were not read (only OpenRouter's pages), so Anthropic-side limits such as the
  reasoning/effort restrictions for Sonnet 5.5 beyond what OpenRouter's JSON states are unchecked.
- Rate-limit numbers for paid models are not published in the pages read (limits.md covers free-model and
  per-IP limits); real 429 behaviour unknown.
- 402 vs 403 for an exhausted key limit is documented inconsistently (see section 6).
