# 018 — Recognition routes and voice actions: Action Log

Recognition settings describe the preferred model. A buffered request may use a different route. The catalog, service test and History keep the actual model and route so a successful fallback does not claim that live captioning worked. Disabling captions prevents the live audio upload.

Local mode sends no audio to a provider. Optional cleanup can send recognized text, plus editor context only when enabled. Translation compares the selected text locally before insertion but never sends it to the service. Ordered replacements still apply to successful translations and selection edits. Neither action may replace a selection with the original speech on failure.

Ask has a separate choice for sharing the selection. After recognition, search and writing have 100 seconds to return an answer. The card displays the answer and sources without inserting them. Only the spoken question belongs in History and character counts.

The [half-second capture minimum](../013-compatibility/002-validation.md) stays separate from provider and cleanup thresholds. In the reference, `RecorderOrchestrator` cancels short captures before the provider’s 300 ms check can matter.

## Open issues

Protocol checks use local endpoints. They do not establish that a provider’s current credentials, quotas or remote models work. Windows application matching has no live UI Automation check.
