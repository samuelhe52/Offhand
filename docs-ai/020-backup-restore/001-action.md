# 020 — Moving to the fork through backups: Action Log

The old app remains the source of the export. The fork neither searches for an installed database nor copies a profile at launch. JSON and ZIP imports show the changes first. A one-use confirmation covers the source and the destination state. Replacing a file locally or on WebDAV invalidates the preview.

The difference between absent and empty History is intentional. Absent preserves existing entries; an empty list replaces them with none. Shortening retention without replacing History needs an explicit decision because it can expire existing audio later. Imported clips start a new retention period on this device. A legacy microphone ID or an unsupported shortcut cannot replace the working local choice.

For retired ONNX settings, the fork selects the corresponding Qwen or FunASR model where available and SenseVoice Small otherwise. Download the new weights in Voice engine. The backup contains no model files.

Audio without History goes into a new recovery folder. All Data carries those clips forward without linking them to colliding IDs or including unrelated files added later. A WebDAV upload remains a separate choice. Its local snapshot ends before network transfer, so a slow upload does not block a History retry. If the server cannot distinguish old archives from folders, SayIt warns instead of deleting them.

Withdrawal authority stays local. A matching submission receipt survives restoring a backup on the same installation. A foreign correction ID alone cannot prove ownership. Use the submitting installation to withdraw it. Consent to send a new sample is never portable.

## Open issues

The local tests use synthetic backups, including corrupt members, and a loopback WebDAV server. They do not establish compatibility with every remote server. Do not remove the original profile until the restored clips have been checked.
