# 007 — Local recognition and model memory: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-08-06 · reconstructed from project history |

The move away from the old ONNX engine changed the model format. New weights required a download. Keeping a loaded model avoids the cost of loading and warming it on every turn, but can tie up gigabytes while the app sits in the tray.
