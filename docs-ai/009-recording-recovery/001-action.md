# 009 — Recording recovery across disconnects: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-09-09 | Saved audio at the end of recording and surfaced lost connections and timeouts. | `70b4204` |
| 2026-10-13 | Added recovery for a crashed main window, lost keyboard hook or corrupt database. | `3710ff9` |

`0.2.0` separated no text, failed delivery and timeout. The user can replay a retained clip and [retry from History](../002-history-routing/000-plan.md). In `v0.2.7`, abandoning a late result can suppress insertion without discarding the returned text. The [native session](../014-native-dictation/000-plan.md) must keep those decisions independent.
