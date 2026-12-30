# 030.003 — A dashboard, tabs in Settings, and honest figures

## Context

The maintainer used the second version. The size of 1.0 was too large, Appearance felt wrong as a panel, a click was needed to see the words of a group, and nobody could tell what "501×" on Usage meant. FlClash's dashboard was named as the example for Home.

## Decision

| Choice | Reason |
| --- | --- |
| The size is 0.9 by default. | 0.8 was too small in use and 1.0 too large. |
| Settings has four tabs: General, Appearance, Data and Help. Nothing in it is a panel. | A panel is for editing one thing beside what it belongs to. Appearance belongs to nothing on the page behind it, and covered part of what it changes. |
| Home is a dashboard: whether Offhand is ready, the last seven days, and what the next dictation will use. The fixed seven days are superseded by [036](../036-usage-range/000-plan.md). | Each card is both the state and the way to change it. The large button starts a dictation, so the app can be tried before its shortcut is known. |
| The words of a group are on the page, three rows of them until the rest is asked for. New words are typed there. | The words are what the page is for. A panel for them was a step without a purpose. |
| Time saved is the time that typing would take at the person's own speed, less the time spent talking and waiting. | The old figure assumed 50 characters a minute for every language and did not subtract the dictation itself. On the maintainer's own history it claimed almost 20 hours, where about 3 are plausible. |
| The typing speed is a setting on Usage, at 50 words a minute by default. | The result depends on it more than on anything else. [A study of 168,000 people](https://userinterfaces.aalto.fi/136Mkeystrokes/) found 52 on average. |
| A Chinese or Japanese character counts as one word, and as two thirds of a word of typing. | Word processors count them so. The two thirds are an estimate from the keystrokes of pinyin input; no measurement was found. |
| An edit of selected text counts by what was said, not by the text that came out. | The person had written that text before. A short instruction for a long passage would claim hours. |
| Speed, figures per day and the time of day over long ranges are gone. [036](../036-usage-range/000-plan.md) brings back daily word counts as a calendar. | None of them led to anything. |
| Formatting rules are also shown while AI cleanup is on. | They apply whenever cleanup is skipped or fails. |

Flutter does not report the Mac's Reduce Motion setting, so until now it had no effect. `MainFlutterWindow.swift` reports it and `main.dart` hands it on. An `AnimatedSize` that may take no time fails while it is laid out, which is why `Growing` in `rows.dart` leaves the animation out.

## Open issues

- Someone who types faster than they speak sees no time saved. That is correct, but it says nothing about comfort.
