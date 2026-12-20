# 015 — Feedback after a failed paste: Plan

| | |
| --- | --- |
| **Status** | Superseded by [027 · Paste at the cursor](../027-cursor-paste/000-plan.md) ([original action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 1 · [Dictation](../README.md#new-implementation) |

The [transcript card](../003-paste-recovery/000-plan.md) makes text recoverable but can cover the app where the user is working. Offer **Show transcript when paste fails**, on by default, including for old backups.

## Decision

When off, sound one system bell after releasing any temporary recording mute. Do not show a card or toast, copy the transcript as a fallback or retry the paste. Respect clipboard protection and any newer clipboard value. History still follows the user’s retention choices. If History is off, explain in Settings that a failed result may be unrecoverable. Do not secretly retain it.

Treat a non-editable target, changed focus, an error, an unconfirmed paste or an insertion timeout as one final outcome. The active turn alone may notify. A late callback cannot notify twice. Leave [Ask and translation error cards](../012-voice-actions/000-plan.md) alone.

The 15-second timeout and native paste dispatch must compete for the same one-use permission. If the deadline wins, revoke the pending paste even if no new turn starts. If the OS already received the paste, report it as unconfirmed. Never resend it.

## Acceptance

Run each failure with the switch on and off. Pause just before dispatch, let the timeout expire, resume and expect zero pastes. Repeat after dispatch: expect one attempt and one notification even if confirmation arrives late. Cover muted feedback, History off and a newer clipboard value. Success, cancellation, an empty transcript and a superseded result must not ring.
