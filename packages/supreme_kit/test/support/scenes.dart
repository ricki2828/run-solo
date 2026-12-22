import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'kit.dart';

/// A thing that happens [at] so many milliseconds into a scene: a real tap
/// on [tap], or only the host moving on (a clock, a sensor).
class Beat {
  const Beat(this.at, [this.tap]);
  final int at;
  final String? tap;
}

/// A small screen that mirrors one of the prototype's scenes. [build] gets
/// how many of [beats] have happened.
class Scene {
  const Scene(this.name, this.length, this.build, [this.beats = const []]);
  final String name;

  /// Milliseconds.
  final int length;
  final Widget Function(int beat) build;
  final List<Beat> beats;
}

/// Example numbers only, the prototype's.
final List<Scene> scenes = [
  Scene('icon_draw_sheet', 3200, _iconSheet, const [Beat(2250)]),
  Scene('press_done', 1700, _pressDone, const [Beat(400, 'DONE'), Beat(620)]),
  Scene('set_to_rest', 3700, _setToRest, const [
    Beat(500),
    Beat(1600),
    Beat(2600),
  ]),
  Scene('rest_last3_over', 5100, _lastThree, const [
    Beat(500),
    Beat(1500),
    Beat(2500),
    Beat(3500),
    Beat(3920),
  ]),
  Scene('zone_wipe', 3500, _zoneWipe, const [
    Beat(400),
    Beat(1020),
    Beat(1640),
    Beat(1800),
    Beat(2620),
  ]),
  Scene('best_moment', 3300, _best, const [Beat(2380)]),
  Scene('streak', 3500, _streak, const [Beat(1500), Beat(2150), Beat(2570)]),
  Scene('empty_state', 2200, _empty),
  Scene('tabs', 4600, _tabs, const [
    Beat(400, 'History'),
    Beat(1400, 'Progress'),
    Beat(2400, 'Settings'),
    Beat(3400, 'Home'),
  ]),
  Scene('stepper_toggle', 3200, _stepperToggle, const [
    Beat(400, 'More'),
    Beat(1300, 'More'),
    Beat(2200, 'Voice cues'),
  ]),
];

/// Taps by the words a person would look for: on screen, else read out.
Finder tapTarget(String words) {
  final text = find.text(words);
  return text.evaluate().isNotEmpty ? text : find.bySemanticsLabel(words);
}

Widget _screen(List<Widget> children) => ColoredBox(
  color: paper,
  child: Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  ),
);

Widget _card(
  Widget child, {
  Color color = Colors.white,
  double radius = 20,
  EdgeInsets padding = const EdgeInsets.all(18),
}) => DecoratedBox(
  decoration: BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(radius),
  ),
  child: Padding(padding: padding, child: child),
);

const _gap = SizedBox(height: 12);

// 1. The icons.

Widget _iconSheet(int beat) {
  const plan = LaneDraw(
    draw: Duration(milliseconds: 700),
    gap: Duration(milliseconds: 140),
  );
  Widget small(double size, int i) => LaneIconDraw(
    LaneIcons.run,
    size: size,
    color: ink,
    delay: Duration(milliseconds: 1300 + i * 60),
  );
  Widget surface(String name, Color color, Color on, int i) => Expanded(
    child: _card(
      Column(
        children: [
          LaneIconDraw(
            LaneIcons.run,
            size: 32,
            color: on,
            delay: Duration(milliseconds: 1450 + i * 60),
          ),
          const SizedBox(height: 4),
          Text(name, style: runLook.bodyAt(12, 15, color: on)),
        ],
      ),
      color: color,
      radius: 16,
      padding: const EdgeInsets.symmetric(vertical: 12),
    ),
  );
  return _screen([
    for (var row = 0; row < 3; row++)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            for (var i = row * 4; i < row * 4 + 4; i++) ...[
              if (i % 4 > 0) const SizedBox(width: 8),
              Expanded(
                child: _card(
                  Column(
                    children: [
                      LaneIconDraw(
                        approved[i].$1,
                        size: 32,
                        color: ink,
                        delay: Duration(milliseconds: 200 + i * 55),
                        timing: const LaneDraw(
                          draw: Duration(milliseconds: 420),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        approved[i].$2,
                        style: runLook.bodyAt(12, 15, color: runLook.inkQuiet),
                      ),
                    ],
                  ),
                  radius: 16,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ],
          ],
        ),
      ),
    _card(
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (beat == 0)
            const LaneIconDraw(
              LaneIcons.run,
              size: 96,
              color: ink,
              delay: Duration(milliseconds: 950),
              timing: plan,
            )
          else
            const LaneIconLap(
              LaneIcons.run,
              on: true,
              lapOnMount: true,
              size: 96,
              color: ink,
              accent: runBlue,
            ),
          small(16, 0),
          small(24, 1),
          small(32, 2),
        ],
      ),
      radius: 16,
      padding: const EdgeInsets.fromLTRB(18, 12, 24, 12),
    ),
    const SizedBox(height: 8),
    Row(
      children: [
        surface('On paper', paper, ink, 0),
        const SizedBox(width: 8),
        surface('On Run blue', runBlue, Colors.white, 1),
        const SizedBox(width: 8),
        surface('On Gym pink', gymPink, gymInk, 2),
      ],
    ),
  ]);
}

// 2. Gym: set done, then rest.

Widget _gymCard(Widget child) => _screen([
  _card(SizedBox(height: 356, child: child), color: gymPink, radius: 24),
]);

/// The four states of a set, each named.
Widget pipStates({required bool slim}) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (final (i, (state, name)) in const [
      (SetPipState.done, 'done'),
      (SetPipState.logged, 'just logged'),
      (SetPipState.now, 'current'),
      (SetPipState.todo, 'to come'),
    ].indexed) ...[
      if (i > 0) const SizedBox(width: 8),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SetPip(number: i + 1, state: state, slim: slim, look: gymLook),
            const SizedBox(height: 6),
            Text(name, style: gymLook.bodyAt(12, 16)),
          ],
        ),
      ),
    ],
  ],
);

Widget gymSet(SetPipState third) {
  Widget value(String number, String unit) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Text(number, style: gymLook.displayAt(56)),
      const SizedBox(width: 8),
      Text(unit, style: gymLook.displayAt(30)),
    ],
  );
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Set 3 of 3',
        style: gymLook.bodyAt(
          15,
          20,
          color: gymLook.inkMuted,
          weight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      Text('DUMBBELL BENCH PRESS', style: gymLook.displayAt(28)),
      const SizedBox(height: 16),
      Row(
        children: [
          for (var i = 1; i <= 3; i++) ...[
            if (i > 1) const SizedBox(width: 8),
            Expanded(
              child: SetPip(
                number: i,
                state: i == 3 ? third : SetPipState.done,
                look: gymLook,
              ),
            ),
          ],
        ],
      ),
      const Spacer(),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [value('10', 'REPS'), value('22', 'KG')],
      ),
      const Spacer(),
      LanePressable(
        onTap: () {},
        color: ink,
        lapColors: [gymLook.lapOuter, gymLook.lapInner],
        child: Text('DONE', style: gymLook.displayAt(30, gymLook.onInk)),
      ),
    ],
  );
}

Widget _pressDone(int beat) =>
    _gymCard(gymSet(beat >= 2 ? SetPipState.logged : SetPipState.now));

Widget _rest(int seconds, {bool over = false}) => _gymCard(
  RestClock(
    remaining: Duration(seconds: seconds),
    total: const Duration(seconds: 90),
    text: '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
    over: over,
    look: gymLook,
  ),
);

Widget _setToRest(int beat) =>
    beat == 0 ? _gymCard(gymSet(SetPipState.logged)) : _rest(91 - beat);

Widget _lastThree(int beat) =>
    beat < 5 ? _rest(4 - beat) : _rest(0, over: true);

// 3. Run: pace and zone change.

Widget _zoneWipe(int beat) {
  final hr = const ['142', '148', '155', '163'][beat < 3 ? beat : 3];
  final hard = beat >= 4;
  TextStyle body(double size) =>
      runLook.bodyAt(size, size * 1.33, weight: FontWeight.w600);
  return _screen([
    SizedBox(
      height: 640,
      child: ZoneWipe(
        color: runLook.zones[hard ? 3 : 1],
        radius: 24,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 64, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const LaneIcon(LaneIcons.heart, size: 44, color: ink),
                          const SizedBox(width: 12),
                          ClickNumber(hr, style: runLook.displayAt(64)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        hard ? 'Zone 4 hard' : 'Zone 2 steady',
                        style: body(18),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const LaneIcon(LaneIcons.pace, size: 32, color: ink),
                          const SizedBox(width: 8),
                          Text('Pace', style: body(18)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            ClickNumber(
                              beat >= 5 ? '4:45' : '5:10',
                              style: runLook.displayAt(120),
                            ),
                            const SizedBox(width: 8),
                            Text('/km', style: body(20)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const LaneIcon(LaneIcons.run, size: 32, color: ink),
                      const SizedBox(width: 10),
                      Text('3.20 km', style: runLook.displayAt(40)),
                    ],
                  ),
                ],
              ),
            ),
            Positioned(
              right: 14,
              top: 16,
              bottom: 16,
              width: 34,
              child: _Ladder(hard ? 4 : 2),
            ),
          ],
        ),
      ),
    ),
  ]);
}

/// The zone ladder: its marker carries its own white numbers, so a number is
/// readable while the marker passes over it. A demo part, not a kit piece.
class _Ladder extends StatelessWidget {
  const _Ladder(this.zone);
  final int zone;

  Widget _numbers(Color color) => Column(
    children: [
      for (var z = 5; z >= 1; z--)
        Expanded(
          child: Center(child: Text('$z', style: runLook.displayAt(20, color))),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final step = box.maxHeight / 5;
      const move = SupremeMotion.slow;
      return Stack(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0x73111317), width: 1.5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: _numbers(ink),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: step,
            child: AnimatedSlide(
              offset: Offset(0, 5.0 - zone),
              duration: move,
              curve: SupremeMotion.emphasized,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: ColoredBox(
                  color: ink,
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minHeight: box.maxHeight,
                    maxHeight: box.maxHeight,
                    child: AnimatedSlide(
                      offset: Offset(0, (zone - 5) / 5),
                      duration: move,
                      curve: SupremeMotion.emphasized,
                      child: _numbers(Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

// 4. A real best, and a normal set beside it.

Widget bestCard({bool compact = false}) => BestMoment(
  compact: compact,
  title: 'NEW BEST',
  subject: 'DUMBBELL BENCH PRESS',
  previous: '22',
  value: '24',
  rest: const ['KG', 'x', '10'],
  was: 'was 22 kg x 10 on 8 Dec',
  look: runLook,
);

Widget _best(int beat) => _screen([
  bestCard(),
  _gap,
  AnimatedOpacity(
    opacity: beat == 0 ? 0 : 1,
    duration: SupremeMotion.quick,
    child: _card(
      Row(
        children: [
          if (beat == 0)
            const SizedBox.square(dimension: 32)
          else
            const LaneIconDraw(
              LaneIcons.check,
              size: 32,
              color: ink,
              delay: SupremeMotion.quick,
            ),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('22 KG x 10', style: runLook.displayAt(24)),
              const SizedBox(height: 3),
              Text(
                'same as last time',
                style: runLook.bodyAt(14, 18, color: runLook.inkMuted),
              ),
            ],
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    ),
  ),
]);

// 5. Streak and empty state.

Widget _session(bool done) => SizedBox(
  width: 44,
  child: Stack(
    children: [
      const LanePair(color: Color(0xFFD5D1C4), lane: 5),
      if (done)
        OneShot(
          total: SupremeMotion.base,
          onMount: true,
          builder: (context, ms) => AnimatedBuilder(
            animation: ms,
            builder: (context, _) => LanePair(
              color: gymAccent,
              lane: 5,
              level: phase(ms.value, 0, 240),
            ),
          ),
        ),
    ],
  ),
);

Widget _streak(int beat) => _screen([
  _card(
    Row(
      children: [
        if (beat < 3)
          const LaneIconDraw(
            LaneIcons.streak,
            size: 80,
            color: ink,
            delay: Duration(milliseconds: 150),
            timing: LaneDraw(
              draw: Duration(milliseconds: 520),
              gap: Duration(milliseconds: 120),
            ),
          )
        else
          const LaneIconLap(
            LaneIcons.streak,
            on: true,
            lapOnMount: true,
            size: 80,
            color: ink,
            accent: gymAccent,
          ),
        const SizedBox(width: 16),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                ClickNumber(beat < 3 ? '2' : '3', style: runLook.displayAt(56)),
                const SizedBox(width: 10),
                Text('WEEKS', style: runLook.displayAt(56)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '2 sessions a week keeps it',
              style: runLook.bodyAt(14, 19, color: runLook.inkMuted),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _session(beat >= 1),
                const SizedBox(width: 8),
                _session(beat >= 2),
              ],
            ),
          ],
        ),
      ],
    ),
  ),
]);

Widget emptyRuns() => EmptyState(
  title: 'No runs yet',
  body: 'Your first run shows up here.',
  button: 'Start a run',
  buttonIcon: LaneIcons.run,
  onPressed: () {},
  look: runLook,
);

Widget _empty(int beat) =>
    _screen([_card(emptyRuns(), padding: EdgeInsets.zero)]);

// 6. Everyday touches.

const demoTabs = [
  LaneTab(LaneIcons.home, 'Home'),
  LaneTab(LaneIcons.history, 'History'),
  LaneTab(LaneIcons.progress, 'Progress'),
  LaneTab(LaneIcons.settings, 'Settings'),
];

Widget _tabs(int beat) => _screen([
  LaneTabBar(tabs: demoTabs, index: beat % 4, onSelect: (_) {}, look: runLook),
]);

Widget _stepperToggle(int beat) => _screen([
  _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Weight', style: runLook.bodyAt(16, 22, weight: FontWeight.w600)),
        _gap,
        LaneStepper(
          value: const ['22', '24', '26'][beat < 2 ? beat : 2],
          unit: 'KG',
          onMinus: () {},
          onPlus: () {},
          look: runLook,
        ),
      ],
    ),
  ),
  _gap,
  _card(
    LaneToggle(
      label: 'Voice cues',
      value: beat >= 3,
      onChanged: (_) {},
      look: runLook,
    ),
  ),
]);
