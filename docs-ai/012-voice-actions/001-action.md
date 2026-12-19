# 012 — Translation, Ask and push-to-talk: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-11-23 | Added voice translation and Ask, and removed push-to-talk. | `0e89122` |
| 2026-11-30 | Restored push-to-talk as a shortcut independent of hands-free mode. | `2b86140` |

Ask shows a card and can use a selection or search. A failed translation identifies the untranslated source in its own card. Neither is a [paste failure](../015-paste-feedback/000-plan.md). Push-to-talk returns unbound because the previous version cleared the binding. Restoring the feature must not silently capture a key the user now uses elsewhere.
