# Run endpoint-backed RAG evaluation from the terminal

The evaluator reuses the app's `EdgeAdvisorGateway` for redaction,
clinical/companion routing, prompts, and output safety. It uses the local Zvec
index for hybrid retrieval, and sends chat and embedding requests to one
OpenAI-compatible endpoint. It records retrieved passages, answers, and search
timings; this evaluates inference settings and does not fine-tune model weights.

## Prerequisites

- Flutter/Dart dependencies installed with `flutter pub get`.
- One OpenAI-compatible endpoint exposing `/chat/completions` and `/embeddings`
  under a shared API base URI.
- The app's VisionPsy2 chat model and EmbeddingGemma 2 deployed on that endpoint;
  set `OPENAI_CHAT_MODEL` or `OPENAI_EMBEDDING_MODEL` if the server uses
  different aliases. Embeddings must match the bundled index's 768-dimensional
  contract.
- On macOS, the CLI resolves the Zvec native library from its package SDK cache;
  set `ZVEC_LIBRARY_PATH` to override that lookup.

Set the endpoint configuration in your shell. `OPENAI_API_URL` is the API
version root (for example `https://host.example/v1`); trailing slashes are
normalized. `OPENAI_API_KEY` is optional and is sent only as a bearer token; it
is never written to the report. `OPENAI_CHAT_MODEL` defaults to the endpoint
model ID `VisionPsy2-850M-q4_k_m-imat` (without the `.gguf` file extension), and
`OPENAI_EMBEDDING_MODEL` defaults to `embeddinggemma-2-UD-Q4_K_XL`. Set either
variable if your endpoint uses a different deployment alias. Chat and
embeddings may be served by different deployments on the same endpoint.

```sh
flutter pub get
export OPENAI_API_URL="https://host.example/v1"
export OPENAI_API_KEY="your-api-key" # omit if the endpoint does not require auth
# Optional when the endpoint uses IDs different from the app's bundled models:
# export OPENAI_CHAT_MODEL="your-visionpsy2-deployment"
# export OPENAI_EMBEDDING_MODEL="your-embeddinggemma-deployment"
```

### llama.cpp server compatibility

`llama-server` exposes OpenAI-compatible `/v1/chat/completions` and
`/v1/embeddings` routes. This evaluator sends `max_tokens`, `temperature`,
`top_p`, `presence_penalty`, and the configured deterministic `seed`; it also
sends `top_k`, `min_p`, and `chat_template_kwargs: {"enable_thinking": false}`.
The first two are llama.cpp sampler extensions; the template setting disables
model reasoning for the request so it does not consume the answer token
limit. These are not portable OpenAI API fields, and other providers may reject
them.

For EmbeddingGemma, make sure its model preset enables `embedding = true` and
uses the pooling mode required by that model (not `none`); verify that it returns
the bundle's 768-dimensional vectors. A router preset can serve both roles from
one URL, routing each request by its `model` field. For example, the preset can
define an ordinary chat model and a separate embedding model:

```ini
[visionpsy2-deployment]
model = /models/VisionPsy2-850M-q4_k_m-imat.gguf

[embeddinggemma-deployment]
model = /models/embeddinggemma.gguf
embedding = true
pooling = mean
```

Start router mode with `llama-server --models-preset ./models.ini`; configure
`OPENAI_CHAT_MODEL` and `OPENAI_EMBEDDING_MODEL` to match the preset section
names. The global `--embedding`/`--embeddings` flag restricts a dedicated
server to embedding use, so don't use it globally when that same server must
also answer chat completions. If your build cannot configure embeddings per
model, put separate chat and embedding servers behind a shared `/v1` routing
layer. Upstream marks router mode experimental, so pin and test the llama.cpp
build you deploy. See the [llama.cpp server documentation](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md)
for the current routes, router mode, and model-specific options.

## Run retrieval-only evaluation

Use the retrieval-only CLI to evaluate the existing hybrid Zvec search without
chat inference. It needs `OPENAI_API_URL` and `OPENAI_EMBEDDING_MODEL` (plus
`OPENAI_API_KEY` if required); unlike the full RAG evaluator, this command does
not default `OPENAI_EMBEDDING_MODEL`. `OPENAI_CHAT_MODEL` is not used. Label
dataset queries with `relevant_ids` to calculate precision/recall and ranking
metrics.

```sh
dart run tool/evaluation/evaluate_zvec_retrieval.dart \
  --dataset tool/evaluation/my_queries.jsonl \
  --top-k 5 \
  --candidate-limit 40 \
  --min-score 0.65 \
  --output tool/zvec-retrieval-report.json \
  --jsonl-output tool/zvec-retrieval-results.jsonl
```

Use `--faq-questions` instead of `--dataset` for an unlabelled exploratory
pass over all FAQ question variants. The command reports retrieval results and
latency only; it does not generate answers or exercise gateway safety checks.
`--min-score` applies the Zvec service's grounded-score filter. Per-query
endpoint errors are logged and recorded while the remaining queries continue.
Run `dart run tool/evaluation/evaluate_zvec_retrieval.dart --help` for options.

## Run all FAQ questions

This runs every authored English and Vietnamese FAQ question through the
existing gateway, local Zvec retrieval, and the configured chat/embedding
deployments. No GGUF files or Flutter desktop app build are required.

```sh
dart run tool/evaluation/evaluate_local_rag.dart \
  --faq-questions \
  --output tool/faq-eval-report.json \
  --jsonl-output tool/faq-eval-results.jsonl
```

FAQ questions about app features use the companion route; clinical questions
use the RAG route. The FAQ catalog does not include verified relevant Zvec
passage IDs, so the default run is exploratory: it reports answers, routes,
retrieved IDs, and latency, but retrieval precision/recall remain unavailable
until you label the queries.

## Evaluate a labeled JSONL dataset

Create a UTF-8 JSONL file with one object per query, then run it through the
same app gateway and endpoint-backed inference flow:

```sh
dart run tool/evaluation/evaluate_local_rag.dart \
  --dataset tool/evaluation/my_queries.jsonl \
  --output tool/rag-eval-report.json \
  --jsonl-output tool/rag-eval-results.jsonl
```

Each non-empty line is one JSON object. `query` is required. `relevant_ids`
contains the integer IDs of acceptable Zvec passages; omit it for an unlabelled
query, or set it to `[]` for a negative query where no passage should be
returned. `expected_answer_contains` optionally checks for answer phrases, and
`summary` can override values such as `language`, `regimen`, and `streak`.

```jsonl
{"id":"prep-adherence","query":"How do I take PrEP every day?","relevant_ids":[12,37],"expected_answer_contains":["daily"],"summary":{"language":"en","regimen":"PrEP"}}
{"id":"unanswerable","query":"A question the guideline corpus does not cover","relevant_ids":[]}
{"id":"companion","query":"Tell me a short joke"}
```

Replace the example IDs with passage IDs verified for your corpus. You can
first run without `relevant_ids`, inspect `retrieved` in the report, and then
add labels. Use synthetic or de-identified queries because the report contains
query text, generated answers, and retrieved excerpts. The evaluator also logs
each round's input and generated output to standard error while it runs.

## Report and tuning options

The report includes the model names and settings, per-query route/status,
retrieved passage IDs and scores, generated answer and citations, retrieval and
end-to-end latency, and metrics for labeled queries. The answer phrase check is
a simple case-insensitive substring heuristic, not a semantic or clinical
quality score; review answers and citations manually because generated content
is not screened by a client-side answer guard. Endpoint, network, and
request-timeout errors are recorded per query, and evaluation continues so later
cases and the report are preserved.

`--jsonl-output PATH` writes each completed query as one JSON object per line
and flushes it immediately, so completed results remain available if a later
query fails or the run is interrupted. The file is replaced when query
evaluation starts; use a different path from `--output`, which remains the final
aggregate JSON report.

The bundled `assets/models/knowledge_corpus.zvec.bundle` is verified and
extracted to a temporary directory by default. Pass `--collection PATH` to use
an extracted collection directory or another checksummed bundle. Useful
retrieval controls are `--top-k` (default `3`), `--candidate-limit` (default
`40`), `--min-score` (default `0.65`), and `--defer-score` (default `0.70`).
Generation defaults include `--sampling-top-k 20`, `--temperature 0.7`,
`--top-p 0.8`, `--min-p 0.0`, and `--presence-penalty 1.5`. The endpoint gets
standard chat-completions fields plus llama.cpp's `top_k` and `min_p` sampler
extensions. Confirm compatibility if you switch to a different provider. The
endpoint request timeout and total per-query inference deadline are both three minutes. Run
`dart run tool/evaluation/evaluate_local_rag.dart --help` for all options.

## How to read the metrics

- Retrieval statistics use only labelled queries. Precision is micro
  `precision@K` over returned passages (including negative-query results),
  recall is micro `recall@K` over labelled relevant IDs, hit rate and MRR use
  positive queries, and false-alarm rate is the fraction of labelled negative
  queries that returned any passage.
- Retrieval latency measures the app's embedding-plus-Zvec search call;
  end-to-end latency includes the full gateway flow and any answer generation.
- `expected_answer_contains` reports case-insensitive substring coverage and
  exact-phrase-query rate only for generated, accepted responses. This is a
  lightweight heuristic, not a semantic or clinical correctness metric; review
  the saved answers and citations manually.
- `--min-score` controls the retriever cutoff and `--defer-score` controls the
  gateway's higher-level evidence deferral. `--top-k` is the retrieval result
  count; `--sampling-top-k` controls generation token sampling. Generation
  settings are sent to the configured endpoint; model context and runtime
  resource limits are controlled by that service. This evaluates inference
  behavior; it does not fine-tune model weights or replace final phone
  performance and memory testing.