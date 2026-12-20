# 015 — Feedback after a failed paste: Action Log

Superseded by [027 · Paste at the cursor](../027-cursor-paste/000-plan.md). The original design below tied clipboard recovery to the result of the paste.

The card is the default. With **Show transcript when paste fails** off, only the operating system’s bell sounds. If both History and the card are off there may be no way to recover the result. The controls explain that combination rather than saving an undisclosed copy.

The app no longer forces the old Windows window to the foreground or retries a failed paste. A delayed retry could overwrite something copied after the first attempt. Accessibility checks now compare the original window, control and selection; if the target cannot be verified the app prefers recovery to an unsolicited edit.

`Permit` gives dispatch, cancellation and the 15-second deadline one shared decision. A native worker that finishes preparing the clipboard after the deadline cannot send the key event. If dispatch already won, timeout means “not confirmed,” not “safe to try again.” A later acknowledgement cannot ring a second time.

Even when clipboard protection is off, publishing the transcript needs a temporary snapshot. Losing permission between publication and dispatch restores the old clipboard unless another copy has superseded it. If a format cannot be saved safely, block before publication. A successful unprotected paste still leaves the transcript on the clipboard.

Two revoked requests and two authorized requests against a disposable macOS text editor produced exactly two identical insertions.

## Open issues

Editors vary in which accessibility attributes they report. A paste may succeed without enough evidence for SayIt to confirm it. This is why the card does not claim that nothing was inserted.
