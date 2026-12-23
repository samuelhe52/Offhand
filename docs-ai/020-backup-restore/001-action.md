# 020 — Backups and restore: Action Log

JSON and ZIP imports show the changes first. A one-use confirmation covers the source and the destination state. Replacing a file locally or on WebDAV invalidates the preview.

The difference between absent and empty History is intentional. Absent preserves existing entries; an empty list replaces them with none. Shortening retention without replacing History needs an explicit decision because it can expire existing audio later. Imported clips start a new retention period on this device. An unknown microphone ID or an unsupported shortcut cannot replace the working local choice.

Audio without History goes into a new recovery folder. All Data carries those clips forward without linking them to colliding IDs or including unrelated files added later. A WebDAV upload remains a separate choice. Its local snapshot ends before network transfer, so a slow upload does not block a History retry. If the server cannot distinguish old archives from folders, the app warns instead of deleting them.

Imports accept an allowlist of settings. Version 0.3.0 wrote some fields for the original app's benefit and could select a private server; those are ignored or mapped, and a file from the original app is refused. See [028](../028-standalone/000-plan.md).

## Open issues

The local tests use synthetic backups, including corrupt members, and a loopback WebDAV server. They do not establish compatibility with every remote server.
