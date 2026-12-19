# 005 — Settings transfer and full backups: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-07-24 | Added local export, restore and in-app confirmation. | `fc1eb4b` |
| 2026-08-06 | Added selective settings transfer with a preview. | `4c7605e` |
| 2026-08-30 | Added scheduled and manual WebDAV backups with optional history and audio. | `4015cf8` |
| 2026-10-13 | Restricted restored files and protected machine-specific settings. | `c405ccd` |

JSON can carry a complete configuration or selected rules, hotword groups and presets. A full local ZIP includes saved audio. WebDAV defaults to configuration only; multi-gigabyte recordings should not silently consume a remote quota. Configuration can contain API keys. Treat backups as private. [Restore into the fork](../020-backup-restore/000-plan.md) preserves these choices.
