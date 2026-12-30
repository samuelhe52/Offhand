import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../records/dictation.dart';
import '../records/dictation_row.dart';
import '../records/export.dart';
import '../records/history_watcher.dart';
import '../records/playback.dart';
import '../rows.dart';
import '../shell/page.dart';
import '../shell/panel.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key}) : _canceled = false;
  const HistoryPage._recovery() : _canceled = true;

  final bool _canceled;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

/// A line of the list: the title of a day, or one of its dictations.
typedef _Line = ({DateTime day, Dictation? dictation, ItemPosition position});

class _HistoryPageState extends State<HistoryPage> with HistoryWatcher {
  static const _batch = 100;

  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _middle = UniqueKey();
  final _player = Playback();
  Timer? _typing;

  String _keyword = '';
  bool _starred = false;
  bool get _canceled => widget._canceled;

  /// How many to show at most.
  int _limit = _batch;
  bool _more = false;
  bool _loading = false;
  bool _exporting = false;
  String _problem = '';

  /// Grows with every query, so that the answer to an old one is dropped.
  int _query = 0;
  late int _replaced = desktop.historyReplaced;

  List<Dictation> _dictations = const [];
  List<_Line> _lines = const [];

  /// The line of each day and dictation.
  Map<Object, int> _places = const {};

  /// The list grows upwards from here, so what is on screen stays in its place
  /// when a new dictation comes in above it.
  Dictation? _anchor;

  @override
  AppPage get page => AppPage.history;

  @override
  void initState() {
    super.initState();
    _search.addListener(_typed);
  }

  @override
  void dispose() {
    _query++;
    _typing?.cancel();
    _player.dispose();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  void left() => _player.stop();

  @override
  void reload() => unawaited(_load());

  Future<void> _load() async {
    final query = ++_query;
    _loading = true;
    _problem = '';
    try {
      // Always from the first one: a new dictation moves all others, so two
      // queries could miss or repeat one. One more tells whether there are more.
      final found = await desktop.core.call('query_history', {
        if (_canceled)
          'canceledOnly': true
        else ...{
          'keyword': _keyword,
          'favoriteOnly': _starred,
        },
        'offset': 0,
        'limit': _limit + 1,
      });
      if (query != _query) return;
      setState(() {
        _loading = false;
        _show((found! as List).cast<Json>());
      });
    } catch (failure) {
      if (query != _query) return;
      setState(() {
        _loading = false;
        _problem = '$failure';
      });
    }
  }

  void _show(List<Json> found) {
    final known = {
      for (final dictation in _dictations) dictation.entry.id: dictation,
    };
    final before = _dictations;
    _more = found.length > _limit;
    _dictations = [
      for (final entry in found.take(_limit).map(Entry.new))
        (known[entry.id]?..entry = entry) ?? Dictation(entry),
    ];
    final kept = _dictations.toSet();
    _anchor = _atTop || _anchor == null
        ? null
        : before
              .skip(before.indexOf(_anchor!))
              .where(kept.contains)
              .firstOrNull;
    _anchor ??= _dictations.firstOrNull;
    _arrange();
    final playing = _dictations
        .where((dictation) => dictation.entry.id == _player.id)
        .firstOrNull;
    if (_replaced != desktop.historyReplaced ||
        playing?.entry.hasAudio != true) {
      _player.stop();
    }
    _replaced = desktop.historyReplaced;
  }

  bool get _atTop => !_scroll.hasClients || _KeepsTop.isAtTop(_scroll.position);

  void _arrange() {
    final days = <DateTime, List<Dictation>>{};
    for (final dictation in _dictations) {
      final DateTime(:year, :month, :day) = dictation.entry.time;
      (days[DateTime(year, month, day)] ??= []).add(dictation);
    }
    _lines = [
      for (final MapEntry(key: day, value: dictations) in days.entries) ...[
        (day: day, dictation: null, position: ItemPosition.start),
        for (final (index, dictation) in dictations.indexed)
          (
            day: day,
            dictation: dictation,
            position: ItemPosition.get(index, dictations.length),
          ),
      ],
    ];
    _places = {
      for (final (index, line) in _lines.indexed)
        line.dictation ?? line.day: index,
    };
  }

  void _typed() {
    _typing?.cancel();
    // Pinyin on its way to becoming Chinese is not worth a search.
    if (!_search.value.composing.isCollapsed) return;
    if (_search.text.trim() == _keyword) return;
    _typing = Timer(const Duration(milliseconds: 300), _filter);
  }

  /// Shows what the search field and the switch ask for.
  void _filter({bool? starred}) {
    _typing?.cancel();
    final keyword = _search.text.trim();
    starred ??= _starred;
    if (keyword == _keyword && starred == _starred) return;
    _player.stop();
    if (_scroll.hasClients) {
      _scroll.jumpTo(_scroll.position.minScrollExtent);
    }
    setState(() {
      _keyword = keyword;
      _starred = starred!;
      _limit = _batch;
      _show(const []);
      reload();
    });
  }

  /// A dictation above the anchor would open upwards, away from the pointer.
  void _toggle(Dictation dictation, BuildContext row) {
    if (!_atTop && _places[dictation]! < _places[_anchor]!) {
      final box = row.findRenderObject()! as RenderBox;
      final list = RenderAbstractViewport.of(box) as RenderBox;
      final top = box.localToGlobal(Offset.zero, ancestor: list).dy;
      setState(() => _anchor = dictation);
      _scroll.position.correctPixels(-top);
    }
    dictation.open = !dictation.open;
    if (!dictation.open && _player.id == dictation.entry.id) _player.stop();
  }

  Future<void> _export(String format) async {
    // The search may still be waiting for more typing.
    _filter();
    setState(() => _exporting = true);
    try {
      await exportRecords(
        desktop,
        title: desktop.l('history.export'),
        name:
            'offhand-history-'
            '${DateFormat('yyyy-MM-dd-HHmmss').format(DateTime.now())}',
        format: format,
        which: {'keyword': _keyword, 'favoriteOnly': _starred},
      );
    } catch (failure) {
      desktop.error(failure);
    }
    if (mounted) setState(() => _exporting = false);
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:prefs, :l, :t) = Desktop.of(context);
    final warnings = [
      if (!_canceled && !prefs.flag('historyEnabled'))
        (
          t('New dictations are not being saved', '新听写内容不会保存'),
          t('Save them', '开始保存'),
          () => unawaited(desktop.save({'historyEnabled': true})),
        ),
      if (_problem.isNotEmpty)
        (_problem, l('common.retry'), () => setState(reload)),
    ];
    Widget body(double margin) => Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            margin,
            _canceled ? FadedTop.height : pageBarHeight,
            margin,
            0,
          ),
          child: AnimatedSections(
            children: [
              for (final (warning, name, action) in warnings)
                Padding(
                  key: ValueKey(warning),
                  padding: const EdgeInsets.only(bottom: 20),
                  child: SettingSection(
                    header: const SizedBox.shrink(),
                    rows: [
                      WarningRow(
                        warning,
                        action: TextButton(
                          onPressed: action,
                          child: Text(name),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: _list(
              context,
              margin,
              below: !_canceled && warnings.isEmpty,
            ),
          ),
        ),
      ],
    );
    if (_canceled) {
      return Panel(
        title: l('history.canceled'),
        body: body(ListInsets.wide.margin),
      );
    }
    return PageFrame(
      page: AppPage.history,
      actions: _actions(context),
      body: body,
    );
  }

  List<Widget> _actions(BuildContext context) {
    final l = desktop.l;
    return [
      SizedBox(
        // A small window needs the room for the title and the buttons.
        width: (MediaQuery.widthOf(context) / 4).clamp(140, 280),
        child: SearchField(
          controller: _search,
          fill: context.raisedSurfaceLevel.colorOf(context.colorScheme),
          hintText: l('history.searchPlaceholder'),
        ),
      ),
      const SizedBox(width: 8),
      IconButton(
        tooltip: l('history.filterFavorites'),
        isSelected: _starred,
        onPressed: () => _filter(starred: !_starred),
        icon: GlyphIcon(AppGlyphs.star, fill: _starred ? 1 : 0),
      ),
      IconButton(
        tooltip: l('history.canceled'),
        onPressed: () {
          _player.stop();
          showPanel<void>(context, const HistoryPage._recovery());
        },
        icon: const GlyphIcon(AppGlyphs.backupRestore),
      ),
      PopupAnchor(
        targetBuilder: (open) => IconButton(
          tooltip: l('history.export'),
          onPressed: _exporting ? null : open,
          icon: const GlyphIcon(AppGlyphs.download),
        ),
        popupBuilder: (_) => PopupMenu(
          items: [
            for (final (index, (format, label)) in [
              ('json', 'JSON'),
              ('csv', 'CSV'),
              ('txt', '${desktop.t('Plain text', '纯文本')} (.txt)'),
            ].indexed)
              PopupMenuItem(
                label: label,
                // Says which dictations go into the file.
                section: index > 0
                    ? null
                    : PopupMenuSection(
                        title: [
                          l(
                            _starred
                                ? 'history.filterFavorites'
                                : 'history.filterAll',
                          ),
                          if (_search.text.trim() case final keyword
                              when keyword.isNotEmpty)
                            keyword,
                        ].join(' · '),
                      ),
                onPressed: () => unawaited(_export(format)),
              ),
          ],
        ),
      ),
    ];
  }

  /// With [below], rows leave under the title and not at a hard edge.
  Widget _list(BuildContext context, double margin, {required bool below}) {
    final l = desktop.l;
    final side = EdgeInsets.symmetric(horizontal: margin);
    final first = _places[_anchor] ?? 0;
    final found = _keyword.isEmpty
        ? null
        : RegExp(RegExp.escape(_keyword), caseSensitive: false, unicode: true);
    return CustomScrollView(
      controller: _scroll,
      physics: const _KeepsTop(),
      clipBehavior: below ? Clip.none : Clip.hardEdge,
      center: _middle,
      slivers: [
        SliverPadding(
          padding: side,
          sliver: SliverList.builder(
            itemCount: first,
            itemBuilder: (_, index) => _line(first - 1 - index, found),
          ),
        ),
        if (_lines.isEmpty)
          SliverFillRemaining(
            key: _middle,
            child: _loading
                ? const Center(child: ActivityIndicator(size: 28))
                : _problem.isNotEmpty
                ? null
                : NullStatus(
                    description: l(
                      _canceled
                          ? 'history.emptyCanceled'
                          : _keyword.isNotEmpty
                          ? 'history.emptyNoMatch'
                          : _starred
                          ? 'history.emptyFavorites'
                          : 'history.empty',
                    ),
                    illustration: _canceled
                        ? const _Picture(AppGlyphs.volume)
                        : _keyword.isNotEmpty
                        ? Illustration.search
                        : _Picture(_starred ? AppGlyphs.star : AppGlyphs.clock),
                  ),
          )
        else
          SliverPadding(
            key: _middle,
            padding: side.copyWith(bottom: 16 + context.bottomInset),
            sliver: SliverPrismList(
              itemCount: _lines.length - first + 1,
              findChildIndexCallback: (key) => switch (key) {
                ValueKey<Object>(:final value) => switch (_places[value]) {
                  final place? when place >= first => place - first,
                  _ => null,
                },
                _ => null,
              },
              itemBuilder: (_, index) => first + index < _lines.length
                  ? _line(first + index, found)
                  : _moreButton(),
            ),
          ),
      ],
    );
  }

  void _loadMore() {
    if (_loading) return;
    setState(() {
      _limit += _batch;
      reload();
    });
  }

  Widget _moreButton() => !_more
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Center(
            child: TextButton(
              onPressed: _loadMore,
              child: Text(
                desktop.l(_loading ? 'common.loading' : 'history.loadMore'),
              ),
            ),
          ),
        );

  Widget _line(int index, RegExp? found) {
    final (:day, :dictation, :position) = _lines[index];
    if (dictation == null) {
      final leading = context.listInsets.leading;
      return ListHeader(
        key: ValueKey<Object>(day),
        title: _dayTitle(day),
        padding: EdgeInsets.fromLTRB(leading, index == 0 ? 4 : 28, leading, 6),
      );
    }
    return DictationRow(
      key: ValueKey<Object>(dictation),
      dictation: dictation,
      position: position,
      player: _player,
      found: found,
      onToggle: (row) => _toggle(dictation, row),
    );
  }

  String _dayTitle(DateTime day) {
    final Desktop(:l, :chinese, :locale) = desktop;
    final now = DateTime.now();
    final name = switch (day) {
      _ when day == DateTime(now.year, now.month, now.day) => 'record.today',
      _ when day == DateTime(now.year, now.month, now.day - 1) =>
        'record.yesterday',
      _ => null,
    };
    return name == null
        ? DateFormat.yMMMMd(locale).format(day)
        : l('record.dayPrefix', {
            'day': l(name),
            'date': DateFormat.MMMMd(locale).format(day),
          });
  }
}

/// Keeps the top of the list on screen when it grows upwards, and otherwise
/// what the person is reading.
class _KeepsTop extends ScrollPhysics {
  const _KeepsTop({super.parent});

  static bool isAtTop(ScrollMetrics list) =>
      list.pixels < list.minScrollExtent + 0.5;

  @override
  _KeepsTop applyTo(ScrollPhysics? ancestor) =>
      _KeepsTop(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final growth = newPosition.minScrollExtent - oldPosition.minScrollExtent;
    return growth != 0 && isAtTop(oldPosition)
        ? newPosition.pixels + growth
        : super.adjustPositionForNewDimensions(
            oldPosition: oldPosition,
            newPosition: newPosition,
            isScrolling: isScrolling,
            velocity: velocity,
          );
  }
}

class _Picture implements Illustration {
  const _Picture(this.glyph);

  @override
  final Glyph glyph;

  @override
  bool get isError => false;
}
