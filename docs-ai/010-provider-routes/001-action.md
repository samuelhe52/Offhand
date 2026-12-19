# 010 — Provider profiles and recognition routes: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-09-21 | Grouped models by provider and added custom endpoints and protocol detection. | `8687e9b` |
| 2026-11-03 | Read Doubao replies during upload and retried failed completion with the full recording. | `6c2ade0` |
| 2026-11-30 | Added recognition language selection for supported cloud routes. | `f3266de` |

`AsrHotwordCapability` distinguishes streaming from buffered delivery. OpenAI Live takes keywords on the live route but not its file fallback. Gemini Live sends none live but can use a prompt on fallback. A single yes/no label misstates one of those paths. See [recognition routes](../018-recognition-routes/000-plan.md).
