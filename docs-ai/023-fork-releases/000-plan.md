# 023 — Separate installation and signed updates: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 5 · [Release](../README.md#new-implementation) |

A new bundle ID alone cannot isolate fixed data directories. The [old update path](../004-updates/000-plan.md) also lets the speech server select the update source. A checksum supplied with an installer cannot identify the publisher.

## Decision

Give the fork distinct installer, application, data, log, autostart and single-instance identities. Keep its release key and feed independent of speech and backup configuration. Do not fall back to upstream installers. Preserve background download, deferred installation, restart and manual recovery. Do not interrupt a recording. Keep the existing AGPL-3.0 license and contributor attribution. Offer corresponding source to downloaders and remote service users.

## Acceptance

Test side-by-side installation and [explicit restore](../020-backup-restore/000-plan.md) where possible. Check wrong keys, altered downloads, interrupted updates, rollback and uninstall without touching the old profile. Record platform and signing gaps. Preparing a release does not authorize a push, publication or public trial.
