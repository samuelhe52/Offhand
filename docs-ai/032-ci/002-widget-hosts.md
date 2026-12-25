# 032.002 — When to run widget tests on Windows

The Mac job runs the entire Flutter suite, including the Windows variant. That variant supplies Windows settings and key handling, but it still uses the host's fonts. Keep a second host for changes to `windows_test.dart` or `flutter_test_config.dart`, which selects the font. Ordinary page and test edits no longer start Windows. Native builds, uncertain diffs and weekly runs keep their existing coverage.

In [#87](https://github.com/samuelhe52/Offhand/actions/runs/51821039587) and [#88](https://github.com/samuelhe52/Offhand/actions/runs/51821435767), Windows spent 73–95 seconds on setup for one 11–15 second test. The jobs ran in parallel, so skipping Windows mostly saves runner time, not elapsed time.

Keep the SDK cache. Restoring it on macOS took 35–56 seconds, versus 69 seconds to download and unpack on a [cache miss](https://github.com/samuelhe52/Offhand/actions/runs/51539791710/job/159289851332). On Windows the [cold install](https://github.com/samuelhe52/Offhand/actions/runs/51584044473/job/159432899066) took 65 seconds, within the 54–70 second range of restores.

[The desktop-only cache benchmark](https://github.com/samuelhe52/Offhand/actions/runs/51823128099) compared three fresh runners per cache and OS with Flutter 3.50.4. Without Android, iOS and web artifacts, median SDK restore fell from 40 to 26 seconds on macOS and from 54 to 49 on Windows. Only the Mac ranges were disjoint. Widget tests and host precaching did not fetch the omitted artifacts.

Widget jobs now cache the desktop SDK separately. The first run still downloads the full SDK and removes mobile and web artifacts before the cache is saved. Native builds and releases keep the full SDK because the benchmark did not exercise them. Both use the same pub dependency cache.
