# 027.002 — Windows editors that report no caret

## Context

The plan kept the original's Windows paste commands, but the rewrite also required a caret from the focused control. Windows Terminal, WeChat, Cursor, Word, PuTTY and most web editors never report one, so they refused every paste. Nobody runs this app on Windows, so the original app (v0.2.7) is the best evidence of what works there.

## Decision

`crates/platform/src/editable.rs` decides in the order v0.2.7 used: caret, control type, window class, then known programs. Each name in it was added after a paste failed in that app, so do not prune the list because an entry looks redundant.

A missing caret no longer refuses a paste, and it also cannot confirm one. The "could not confirm" card appears only when the control looks exactly as it did before the paste, because editors indent, autocorrect and count characters in their own ways.

Some behavior stays stricter than the original. A focus change blocks the paste instead of being reversed. Elevated windows are refused, because Windows drops the keys without an error. Password fields and unreadable selections are refused too.

## Evidence

Type-checked for the `gnu` Windows target, with unit tests for the decision order run on macOS. Nothing was run on Windows, and the shipping `msvc` build was not compiled.

## Open issues

- A shortcut with a main key does nothing while an elevated window has focus. The original used `RegisterHotKey`, which this design does not.
- The first Windows user should try Windows Terminal, WeChat, a Chromium editor and Word before anything else.
