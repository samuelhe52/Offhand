# 013.002 — Local dictation is the release path

Prioritize local recognition followed by optional cloud cleanup. Validate the request and response boundary without a live account. Never send recorded speech to a remote recognizer in local mode. A cleanup failure must leave the raw transcript usable. Do not require live cloud ASR or AI accounts, Windows hardware or a GPU server to complete a stage.

## Comparison cases

The reference is `v0.2.7`. The two WAVs in `fixtures/` are the release’s English and Chinese test clips. No user audio or profile is needed. `cleanup.json` assumes cleanup enabled, a nonempty transcript and a separate AI service. Its `legacy` column describes duration eligibility, not proof of a network call.

| Input | Outcome to keep, unless marked as a change |
| --- | --- |
| Capture fewer than 8,000 mono samples at 16 kHz, even after a longer hold | Discard the turn. At 8,000 samples, run recognition. |
| Cancel during capture | No insertion or History entry. Release the microphone. |
| Toggle with right Command on Mac or right Alt on Windows | Start once per press. Ignore hold events during the toggle turn. Stop at five minutes, with a countdown in the final minute. |
| Push-to-talk on a new profile and after binding | Start unbound. Once bound, press to start, release to stop. No repeated turns from a held key. |
| Dictate into an editor with SayIt hidden twice | Receive audio without activating SayIt. This corrects the first [Mac failure](../011-macos/002-background-and-dock.md). |
| Switch focus before insertion | Change: block the paste instead of restoring focus or targeting the original Windows control in the background. |
| Reject a paste | Keep the transcript if History is enabled. New option: one bell instead of the card. |
| Stall before or after native dispatch for 15 s | Change: a queued paste expires without dispatch. An already dispatched paste is unconfirmed. Exactly one notification either way. |
| Dismiss a tall result card and record on the main or an offset screen | Second local Mac fix: the release can place the indicator over the Dock. The fork keeps the same bottom edge above it. |
| Copy another item after dispatch | Preserve it. Otherwise restore the prior clipboard if protection is on. Change: Windows no longer retries or overwrites a copy made between attempts. |
| Inspect temporary clipboard data on Windows | Exclude it from Windows clipboard history and sync, independently of clipboard restoration. |
| Empty result, error or disconnect after capture | No paste. Distinguish no text from a failed recognition. Retain recoverable audio only under the retention settings. |
| Valid final during the 15 s grace interval with unchanged focus and History on | One paste and one History entry, even with a duplicate final. |
| Escape during grace, then a final with History on | Keep the text in History without inserting. A newer turn also forbids any old paste. |
| No reply before grace expires | End the wait and ignore later replies. With History on, save one `processing_timeout` entry, including the recording only if retained. With History off, save neither. |
| Quiet input or a long pause | Change: no proximity coaching. Do not end the turn for a pause. Confirmed mute with zero signal remains a separate warning and cancellation. |
| Run `zh.wav` then `en.wav` offline with SenseVoice Small, automatic language, CPU | Expect at least three Chinese characters and more than five English words respectively. Unload and repeat the first clip. These are decoding checks, not accuracy measurements. |
| Local recognition says “um Tuesday” in a stable editor, AI disabled | Paste “um Tuesday” once. No audio, text or editor context sent for recognition or cleanup. |
| Same turn with cleanup returning “Tuesday” | Paste “Tuesday” once. On cleanup failure paste “um Tuesday” once instead. Preserve raw and final text separately. Change: use unpadded speech time. |
| Inspect the local test endpoint for that successful request | One request to the configured cleanup endpoint with the prompt and transcript, never the audio. Include surrounding editor text only with explicit context permission. |
| Offline reload or a corrupt download | Use existing verified weights without network access. Never activate incomplete or corrupt downloads. |
| Translate with text selected | Exclude editor content. Insert only a successful translation. Identify the untranslated original on failure. |
| Ask with a selection | Send only the selection as context when enabled. Always return a card, not a paste. |
| Edit a selection | Require context-aware writing for selection and surrounding text. Do not replace a changed selection or read secure fields in any mode. |
| User switches provider, retries from History or loses a live stream | Use the current route for a retry. Respect the fallback model’s capabilities: OpenAI Live loses keyword support on file fallback; Gemini gains prompt support. |
| Edit a preset, dictionary, replacement order, app rule or shortcut | Persist after restart. UI locale does not change recognition language. Overlay, themes, tray and captions follow settings. |
| Restore an old ZIP, then selective JSON | Use `backup.json` with `audio/zh.wav`, then `selected.json`. Work gains “Tauri”. “say it” becomes “SayIt Pro”. Both stay enabled. Retain both presets and play the relocated clip. |
| Import `settings.json` over those settings | Replace included settings and presets. Keep existing History. Old zero idle minutes means Never. |
| Append `audio/en.wav` uncompressed to the sample ZIP. Flip a byte in its PCM data without updating the CRC. | The manifest and first WAV read normally, then the second member fails its CRC. Change: reject without altering settings or audio. The old importer could already have written the first file. |
| History off, expiry, correction or remote backup | No hidden recovery copy. Do not inherit another installation’s consent, withdrawal rights or automatic remote writes. |
| Managed cleanup on but `ready.llm=false` | If a complete client AI profile exists, switch to it and remember the choice. Otherwise keep raw text and report unavailable cleanup. |
| Private server, site and demo | Keep [live admission and quota behavior](../021-trial-service/000-plan.md), correction withdrawal, feedback, notices, diagnostics and both locales. Browser capture does not read desktop context. |
| Install beside the reference app | Use separate data, autostart and signed updates. Do not install in a live turn or accept a speech server’s installer. |
