# 022 — Bilingual site, gateway and browser demo: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 4 · [Service](../README.md#new-implementation) |

The public site and browser demo serve people without a desktop install. A browser can capture a microphone with consent, but it must not receive the same access to editor context as a desktop client.

## Decision

Build English and Chinese static pages from shared Svelte views. Preserve routing, locale links, download information and crawler files. Keep a browser recorder for the demo. Use the [private trial](../021-trial-service/000-plan.md) and its separate quotas. Reject desktop editor context from web clients. Do not expose private server routes through the public gateway.

## Acceptance

Test both locales and redirects through the backend and HTTPS gateway where available. Cover denied microphone access, start, stop, disconnect, quota refusal and retry. Do not treat a README mention of an admin dashboard as evidence that the public tree shipped one.
