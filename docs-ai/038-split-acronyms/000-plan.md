# 038 — Joining split acronyms: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-31 |
| **Related** | [018 Routes](../018-recognition-routes/000-plan.md) |

## Decision

Use recognition’s original case to find runs of isolated capital letters separated by horizontal space. Honor active vocabulary and a small built-in set of technical initialisms independently of decoder hints. Unknown runs of three to six capitals may join in nearby Chinese prose. Avoid enumeration, choices, punctuation, addresses, and arbitrary English initials. Do not merge a known prefix of a longer ambiguous run. Preserve the restored spelling when the all-caps preference lowercases surrounding text. Keep the raw History field unchanged.

## Evidence before implementation

A read-only scan of 1,755 local History records found 42 runs of spaced capitals. Among runs of three or more in records containing Chinese, 10 had saved final text and all 10 appeared joined there; five had no final text. Two-letter runs included ambiguous choices. In English, only four of seven longer runs with final text appeared joined in uppercase. Final text can include AI edits and formatting; these are signals, not labels. This favors a Chinese-context rule for unknown longer runs rather than globally collapsing letters or maintaining an exhaustive dictionary.

## Acceptance

Check technical terms and user spellings with both all-caps modes, short choices, explicit enumeration, address protection, ambiguous English and adjacent Chinese. Keep the change local to transcript formatting, including when cleanup is off.
