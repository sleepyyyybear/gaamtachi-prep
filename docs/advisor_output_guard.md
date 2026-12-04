# Advisor output guard: design and removal

## Former design

The Flutter client's `AdvisorGuard` was designed as a post-generation filter. When wired in, it rejected empty answers and answers over 1,200 characters; required one to five well-formed citations; rejected URL/domain-like text and long digit sequences; and rejected output matching the app's profanity/slur blocklist. Most failures became a generic clinical deferral, while a profanity match became a `badAnswer` failure. It did not check whether an answer was medically correct or supported by its citations, and it did not improve or rewrite the answer.

## Why it was removed

The content rules were broad pattern checks rather than clinical validation. They could hide a useful generated response because it contained a link, a number, unusual citation metadata, or language matched by the blocklist, without determining whether the advice was accurate. The evaluation workflow also could not reliably distinguish a false positive from an actually unsafe answer. In this checkout, the local guard call was already commented out and the HTTP gateway did not invoke it; this removal therefore deletes the unused class and its remaining wiring rather than changing those active response paths. The local RAG path returns generated text and citations without this client-side content filter; the response checks in the HTTP gateway are limited to validating the response's JSON shape and field types.

The guard's empty-output check was disabled in the local gateway before this removal, so removing the remaining guard code does not explain or fix empty model completions. Empty output should be investigated at the model/runtime or generation-configuration layer.

## Current safety boundary

The app no longer contains this post-generation content filter; because no active call site existed in this checkout, this cleanup does not change the model-output policy at runtime. It does not make model output clinically verified. Input redaction, safety routing, and the local RAG evidence threshold remain separate controls. The upstream generation service must provide any required answer-safety review, and its behavior should be validated independently. Malformed HTTP responses are still rejected, but structurally valid answer content is no longer screened for these patterns by the Flutter app.