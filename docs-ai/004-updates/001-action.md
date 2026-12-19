# 004 — Updates without interrupted dictation: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-07-15 | Changed installation and restart handling. | `4680003` |
| 2026-07-16 | Documented the manual upgrade path from 0.0.8. | `5578390` |
| 2026-08-12 | Separated download from installation. | `79c3f8a` |
| 2026-09-24 | Added a reminder card outside recording and transcription. | `c704300` |

The running app owns the handoff to the new installer. Test from the previous version, not just by starting the new one. At `v0.2.7`, `getUpdateBaseUrl` follows the speech backend so one address can select a test environment. The official fallback serves self-hosters without manifests. The [fork release plan](../023-fork-releases/000-plan.md) separates that trust decision.
