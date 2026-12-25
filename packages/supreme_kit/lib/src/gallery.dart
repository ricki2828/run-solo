import 'package:flutter/material.dart';

import 'best_moment.dart';
import 'click_number.dart';
import 'empty_state.dart';
import 'haptics.dart';
import 'icon.dart';
import 'icon_data.dart';
import 'icons.g.dart';
import 'lane_pressable.dart';
import 'lane_stepper.dart';
import 'lane_tab_bar.dart';
import 'lane_toggle.dart';
import 'look.dart';
import 'rest_clock.dart';
import 'set_pip.dart';
import 'zone_wipe.dart';

/// The whole kit on one page, for a hidden route in each app: every icon with
/// its name, and every piece with a replay button. Example numbers only.
class LaneKitGallery extends StatefulWidget {
  const LaneKitGallery({
    super.key,
    required this.look,
    this.showPieces = false,
  });

  final KitLook look;

  /// Opens on the pieces, not the icons.
  final bool showPieces;

  @override
  State<LaneKitGallery> createState() => _LaneKitGalleryState();
}

class _LaneKitGalleryState extends State<LaneKitGallery> {
  late bool _pieces = widget.showPieces;

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Scaffold(
        backgroundColor: look.ground,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: _header(context, look),
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: ValueKey(_pieces),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: _pieces ? _Pieces(look) : _Icons(look),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, KitLook look) => Column(
    children: [
      Row(
        children: [
          Expanded(child: Text('LANES', style: look.displayAt(40))),
          if (Navigator.canPop(context))
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.maybePop(context),
              icon: LaneIcon(LaneIcons.close, size: 24, color: look.ink),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(child: _choice(look, 'Icons', false)),
          const SizedBox(width: 8),
          Expanded(child: _choice(look, 'Pieces', true)),
        ],
      ),
    ],
  );

  Widget _choice(KitLook look, String label, bool pieces) {
    final on = _pieces == pieces;
    return MergeSemantics(
      child: Semantics(
        selected: on,
        child: LanePressable(
          onTap: () => setState(() => _pieces = pieces),
          color: on ? look.ink : look.surface,
          minHeight: 48,
          haptic: null,
          child: Text(
            label,
            style: look.bodyAt(
              16,
              22,
              color: on ? look.onInk : look.ink,
              weight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

BoxDecoration _card(Color color, [double radius = 20]) =>
    BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius));

class _Icons extends StatefulWidget {
  const _Icons(this.look);
  final KitLook look;

  @override
  State<_Icons> createState() => _IconsState();
}

class _IconsState extends State<_Icons> {
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: _card(look.surface),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: LaneToggle(
              label: 'Show selected',
              value: _on,
              onChanged: (on) => setState(() => _on = on),
              look: look,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '${LaneIcons.values.length} icons at 16, 24 and 32',
          style: look.bodyAt(15, 21, color: look.inkMuted),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < LaneIcons.values.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(child: _cell(look, LaneIcons.values[i])),
                const SizedBox(width: 8),
                Expanded(
                  child: i + 1 < LaneIcons.values.length
                      ? _cell(look, LaneIcons.values[i + 1])
                      : const SizedBox(),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text(
          '${LaneIcons.spots.length} drawings for empty screens',
          style: look.bodyAt(15, 21, color: look.inkMuted),
        ),
        const SizedBox(height: 8),
        for (final spot in LaneIcons.spots)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DecoratedBox(
              decoration: _card(look.surface),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: LaneIcon(
                        spot,
                        size: 120,
                        color: look.ink,
                        zoneColors: look.zones,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _name(look, spot),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _name(KitLook look, LaneIconData icon) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(icon.name, style: look.bodyAt(13, 16, color: look.inkQuiet)),
  );

  Widget _cell(KitLook look, LaneIconData icon) => DecoratedBox(
    decoration: _card(look.surface, 16),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final size in const [16.0, 24.0, 32.0])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: LaneIcon(
                    icon,
                    size: size,
                    color: look.ink,
                    accent: look.accent,
                    on: _on,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _name(look, icon),
        ],
      ),
    ),
  );
}

class _Pieces extends StatelessWidget {
  const _Pieces(this.look);
  final KitLook look;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Piece(
        look: look,
        name: 'Button',
        note: 'Two lanes run one lap of the edge.',
        builder: (run) => LanePressable(
          onTap: () {},
          color: look.ink,
          lapColors: [look.lapOuter, look.lapInner],
          trigger: run == 0 ? null : run,
          child: Text('DONE', style: look.displayAt(30, look.onInk)),
        ),
      ),
      _Piece(
        look: look,
        name: 'Set, then rest',
        note: 'The set fills in, the clock runs out, then go.',
        builder: (run) => _SetRest(look, key: ValueKey(run), play: run > 0),
      ),
      _Piece(
        look: look,
        name: 'Tabs',
        note: 'The inner lane runs one lap, then stays lit.',
        builder: (run) => _Tabs(look, key: ValueKey(run), play: run > 0),
      ),
      _Piece(
        look: look,
        name: 'Zone change',
        note: 'The new colour runs in behind one clean edge.',
        builder: (run) => _Zone(look, key: ValueKey(run), play: run > 0),
      ),
      _Piece(
        look: look,
        name: 'A real best',
        note: 'Once, and only for a real one.',
        builder: (run) => BestMoment(
          key: ValueKey(run),
          title: 'NEW BEST',
          subject: 'DUMBBELL BENCH PRESS',
          previous: '22',
          value: '24',
          rest: const ['KG', 'x', '10'],
          was: 'was 22 kg x 10 on 8 Dec',
          // Opening the page is not a best.
          haptic: run == 0 ? null : SupremeHaptic.boundary,
          look: look,
        ),
      ),
      _Piece(
        look: look,
        name: 'Stepper',
        note: 'The number clicks over whole.',
        builder: (run) => _Stepper(look, key: ValueKey(run), play: run > 0),
      ),
      _Piece(
        look: look,
        name: 'Switch',
        note: 'The whole row is the target.',
        builder: (run) => _Toggle(look, key: ValueKey(run), play: run > 0),
      ),
      _Piece(
        look: look,
        name: 'Empty screen',
        note: 'The drawing arrives once, then rests.',
        builder: (run) => DecoratedBox(
          key: ValueKey(run),
          decoration: _card(look.surface),
          child: EmptyState(
            title: 'No runs yet',
            body: 'Your first run shows up here.',
            button: 'Start a run',
            buttonIcon: LaneIcons.run,
            onPressed: () {},
            look: look,
          ),
        ),
      ),
    ],
  );
}

/// One piece: what it is, a replay button, and the piece. [builder] gets how
/// often it was replayed; 0 is the page as it opens.
class _Piece extends StatefulWidget {
  const _Piece({
    required this.look,
    required this.name,
    required this.note,
    required this.builder,
  });

  final KitLook look;
  final String name;
  final String note;
  final Widget Function(int run) builder;

  @override
  State<_Piece> createState() => _PieceState();
}

class _PieceState extends State<_Piece> {
  int _run = 0;

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.name,
                      style: look.bodyAt(18, 24, weight: FontWeight.w600),
                    ),
                    Text(
                      widget.note,
                      style: look.bodyAt(14, 19, color: look.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              LanePressable(
                onTap: () => setState(() => _run++),
                color: look.surface,
                width: 92,
                minHeight: 48,
                haptic: null,
                semanticLabel: 'Replay ${widget.name}',
                child: Text(
                  'Replay',
                  style: look.bodyAt(15, 20, weight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          widget.builder(_run),
        ],
      ),
    );
  }
}

/// Stands in for the host's clock or sensor: rebuilds with how many of
/// [beats] (milliseconds) have passed since it was built, then stops. It is
/// time, not motion, so reduced motion keeps it. Not playing, it is at the end.
class _Beats extends StatefulWidget {
  const _Beats({
    required this.beats,
    required this.play,
    required this.builder,
  });

  final List<int> beats;
  final bool play;
  final Widget Function(int beat) builder;

  @override
  State<_Beats> createState() => _BeatsState();
}

class _BeatsState extends State<_Beats> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: widget.beats.last),
    value: widget.play ? 0 : 1,
    animationBehavior: AnimationBehavior.preserve,
  )..addListener(_onTick);
  late int _beat = _now();

  int _now() {
    final ms = _clock.value * widget.beats.last;
    return widget.beats.where((at) => at <= ms).length;
  }

  void _onTick() {
    final now = _now();
    if (now != _beat) setState(() => _beat = now);
  }

  @override
  void initState() {
    super.initState();
    if (widget.play) _clock.forward();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_beat);
}

class _SetRest extends StatelessWidget {
  const _SetRest(this.look, {super.key, required this.play});
  final KitLook look;
  final bool play;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: _card(look.hero, 24),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: SizedBox(
        height: 320,
        child: _Beats(
          beats: const [600, 1700, 2700, 3700, 4700, 5700, 6100],
          play: play,
          builder: (beat) => beat < 2
              ? _set(beat == 1)
              : RestClock(
                  remaining: Duration(seconds: beat > 6 ? 0 : 6 - beat),
                  total: const Duration(seconds: 6),
                  text: '0:0${beat > 6 ? 0 : 6 - beat}',
                  over: beat > 6,
                  look: look,
                ),
        ),
      ),
    ),
  );

  Widget _set(bool logged) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Set 3 of 3',
        style: look.bodyAt(
          15,
          20,
          color: look.inkMuted,
          weight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text('DUMBBELL BENCH PRESS', style: look.displayAt(28)),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          for (var i = 1; i <= 3; i++) ...[
            if (i > 1) const SizedBox(width: 8),
            Expanded(
              child: SetPip(
                number: i,
                state: i < 3
                    ? SetPipState.done
                    : logged
                    ? SetPipState.logged
                    : SetPipState.now,
                look: look,
              ),
            ),
          ],
        ],
      ),
    ],
  );
}

class _Tabs extends StatefulWidget {
  const _Tabs(this.look, {super.key, required this.play});
  final KitLook look;
  final bool play;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  static const _tabs = [
    LaneTab(LaneIcons.home, 'Home'),
    LaneTab(LaneIcons.history, 'History'),
    LaneTab(LaneIcons.progress, 'Progress'),
    LaneTab(LaneIcons.settings, 'Settings'),
  ];

  /// The tab the reader chose; null while the demo runs.
  int? _picked;

  @override
  Widget build(BuildContext context) => _Beats(
    beats: const [400, 1300, 2200, 3100],
    play: widget.play,
    builder: (beat) => LaneTabBar(
      tabs: _tabs,
      index: _picked ?? beat % _tabs.length,
      onSelect: (i) => setState(() => _picked = i),
      look: widget.look,
    ),
  );
}

class _Zone extends StatelessWidget {
  const _Zone(this.look, {super.key, required this.play});
  final KitLook look;
  final bool play;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 220,
    child: _Beats(
      beats: const [400, 1000, 1600, 1760],
      play: play,
      builder: (beat) => ZoneWipe(
        color: look.zones[beat > 3 ? 3 : 1],
        radius: 24,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  LaneIcon(LaneIcons.heart, size: 44, color: look.ink),
                  const SizedBox(width: 12),
                  ClickNumber(
                    const ['142', '148', '155', '163'][beat > 3 ? 3 : beat],
                    style: look.displayAt(64),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                beat > 3 ? 'Zone 4 hard' : 'Zone 2 steady',
                style: look.bodyAt(18, 24, weight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Stepper extends StatefulWidget {
  const _Stepper(this.look, {super.key, required this.play});
  final KitLook look;
  final bool play;

  @override
  State<_Stepper> createState() => _StepperState();
}

class _StepperState extends State<_Stepper> {
  /// What the reader's own taps added.
  int _added = 0;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: _card(widget.look.surface),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: _Beats(
        beats: const [400, 1200],
        play: widget.play,
        builder: (beat) {
          final kg = 22 + beat * 2 + _added;
          return LaneStepper(
            value: '$kg',
            unit: 'KG',
            onMinus: kg > 2 ? () => setState(() => _added -= 2) : null,
            onPlus: () => setState(() => _added += 2),
            look: widget.look,
          );
        },
      ),
    ),
  );
}

class _Toggle extends StatefulWidget {
  const _Toggle(this.look, {super.key, required this.play});
  final KitLook look;
  final bool play;

  @override
  State<_Toggle> createState() => _ToggleState();
}

class _ToggleState extends State<_Toggle> {
  bool? _picked;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: _card(widget.look.surface),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: _Beats(
        beats: const [500],
        play: widget.play,
        builder: (beat) => LaneToggle(
          label: 'Voice cues',
          value: _picked ?? beat > 0,
          onChanged: (on) => setState(() => _picked = on),
          look: widget.look,
        ),
      ),
    ),
  );
}
