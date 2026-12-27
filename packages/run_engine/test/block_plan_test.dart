import 'package:run_engine/run_engine.dart';
import 'package:test/test.dart';

final start = DateTime(2026, 10, 5); // a Monday

BlockPlan build(IdentityLane lane, int n, {BlockBaseline? b}) =>
    BlockPlanner.build(
      lane: lane,
      perWeek: n,
      start: start,
      baseline: b ?? const BlockBaseline(),
    );

PlanRun steady(
  String id,
  DateTime at, {
  int min = 35,
  double? pace,
  double? m,
}) => PlanRun(
  id: id,
  start: at,
  movingMs: min * 60000,
  distanceM: m ?? min * 160.0,
  kind: PlanRunKind.other,
  truePaceSecPerKm: pace,
);

PlanRun interval(String id, DateTime at, String template) => PlanRun(
  id: id,
  start: at,
  movingMs: 40 * 60000,
  distanceM: 6000,
  kind: PlanRunKind.intervals,
  templateId: template,
);

void main() {
  group('build', () {
    for (final lane in IdentityLane.values) {
      for (var n = 2; n <= 6; n++) {
        test('${lane.name} x$n: 4 weeks, $n a week, test in week 4', () {
          final p = build(lane, n);
          for (var w = 1; w <= 4; w++) {
            expect(p.sessions.where((s) => s.week == w), hasLength(n));
          }
          final tests = p.sessions.where((s) => s.isTest).toList();
          expect(tests, hasLength(1));
          expect(tests.single.week, 4);
          expect(tests.single.role, BlockRole.key);
          expect(p.sessions.every((s) => s.reason.isNotEmpty), isTrue);
          expect(
            p.sessions.any((s) => s.reason.contains('—')),
            isFalse,
            reason: 'no em dashes in user copy',
          );
          // One session per day, in order.
          for (var w = 1; w <= 4; w++) {
            final days = [
              for (final s in p.sessions)
                if (s.week == w) s.dayOffset,
            ];
            expect(days.toSet(), hasLength(n));
            expect(days, [...days]..sort());
          }
        });
      }
    }

    test('reps stay inside each preset range', () {
      for (final lane in IdentityLane.values) {
        for (final s in build(lane, 6).sessions) {
          if (s.kind != BlockKind.interval) continue;
          final p = SessionCatalogue.byId(s.presetId!)!;
          expect(s.reps, inInclusiveRange(p.minReps!, p.maxReps!));
        }
      }
    });

    test('progressive then lighter: AEROBIC key reps 3,4,5 then test 4', () {
      final keys = build(
        IdentityLane.aerobic,
        3,
      ).sessions.where((s) => s.role == BlockRole.key).toList();
      expect(keys.map((s) => s.reps), [3, 4, 5, 4]);
      expect(keys.last.presetId, SessionSpec.norwegian4x4Id);
    });

    test('week 4 is lighter for AEROBIC, week 3 for LONG', () {
      int longMin(BlockPlan p, int w) => p.sessions
          .firstWhere((s) => s.week == w && s.kind == BlockKind.long)
          .minutes!;
      final a = build(IdentityLane.aerobic, 3);
      expect(longMin(a, 4), lessThan(longMin(a, 3)));
      final l = build(IdentityLane.long, 3);
      expect(longMin(l, 3), lessThan(longMin(l, 2)));
      final test = l.sessions.firstWhere((s) => s.isTest);
      expect(test.minDistanceM, 15000);
    });

    test('tests per lane re-measure that lane', () {
      expect(
        build(
          IdentityLane.speed,
          3,
        ).sessions.firstWhere((s) => s.isTest).presetId,
        '400s',
      );
      expect(
        build(IdentityLane.mid, 3).sessions.firstWhere((s) => s.isTest).goalId,
        'd5000',
      );
    });

    test('baseline sizes easy and long runs', () {
      final p = build(
        IdentityLane.aerobic,
        3,
        b: const BlockBaseline(typicalRunMin: 50),
      );
      expect(
        p.sessions
            .firstWhere((s) => s.kind == BlockKind.easy && s.week == 1)
            .minutes,
        50,
      );
      expect(
        p.sessions
            .firstWhere((s) => s.kind == BlockKind.long && s.week == 1)
            .minutes,
        75,
      );
    });

    test('perWeek is clamped to 2..6', () {
      expect(build(IdentityLane.mid, 1).perWeek, 2);
      expect(build(IdentityLane.mid, 9).perWeek, 6);
    });
  });

  group('json', () {
    test('round trips', () {
      final p = build(IdentityLane.speed, 4);
      expect(p.easedCounts, isTrue);
      final back = BlockPlan.tryParse(p.toJson())!;
      expect(back.toJson(), p.toJson());
      expect(back.easedCounts, isTrue);
    });

    test(
      'easedCounts survives json and swaps; absent or non-true is false',
      () {
        final p = build(IdentityLane.aerobic, 3);
        expect(p.easedCounts, isTrue);
        final swapped = p.withSession(p.sessions.first.copyWith(swapped: true));
        expect(swapped.easedCounts, isTrue);

        final raw = p.toJson()..remove('easedCounts');
        final legacy = BlockPlan.tryParse(raw)!;
        expect(legacy.easedCounts, isFalse);
        expect(legacy.toJson().containsKey('easedCounts'), isFalse);
        expect(
          legacy
              .withSession(legacy.sessions.first.copyWith(swapped: true))
              .easedCounts,
          isFalse,
        );

        for (final bad in [false, null, 1, 'true']) {
          final j = p.toJson()..['easedCounts'] = bad;
          expect(BlockPlan.tryParse(j)!.easedCounts, isFalse, reason: '$bad');
        }
      },
    );

    test('damaged or newer files read as no plan', () {
      expect(BlockPlan.tryParse(null), isNull);
      expect(BlockPlan.tryParse({'schema': 99}), isNull);
      expect(BlockPlan.tryParse({'schema': 1, 'lane': 'x'}), isNull);
      final j = build(IdentityLane.mid, 3).toJson();
      (j['sessions'] as List)[0] = {'id': 'x'};
      expect(BlockPlan.tryParse(j), isNull);
    });
  });

  group('resolve', () {
    final plan = build(IdentityLane.aerobic, 3); // key, easy, long
    final key1 = plan.sessions.first;

    test('fresh plan: first session is next, nothing done', () {
      final v = BlockResolver.resolve(plan, [], now: start);
      expect(v.currentWeek, 1);
      expect(v.next!.session.id, 'w1s1');
      expect(v.next!.status, BlockStatus.next);
      expect(v.weekDone, 0);
      expect(v.weekTotal, 3);
      expect(v.nextIsNextWeek, isFalse);
    });

    test('a 4x4 ticks the key, an easy run ticks the easy one', () {
      final runs = [
        interval('a', start.add(const Duration(hours: 7)), key1.presetId!),
        steady('b', start.add(const Duration(days: 1, hours: 7)), min: 30),
      ];
      final v = BlockResolver.resolve(
        plan,
        runs,
        now: start.add(const Duration(days: 2)),
      );
      expect(v.weeks[0][0].status, BlockStatus.done);
      expect(v.weeks[0][0].runId, 'a');
      expect(v.weeks[0][1].status, BlockStatus.done);
      expect(v.weekDone, 2);
      expect(v.next!.session.kind, BlockKind.long);
    });

    test('a run before the plan started does not count', () {
      final v = BlockResolver.resolve(plan, [
        interval(
          'old',
          start.subtract(const Duration(days: 1)),
          key1.presetId!,
        ),
      ], now: start);
      expect(v.weekDone, 0);
    });

    test('another interval type does not tick the key session', () {
      final v = BlockResolver.resolve(plan, [
        interval('x', start.add(const Duration(hours: 7)), '400s'),
      ], now: start.add(const Duration(days: 1)));
      expect(v.weeks[0][0].status, isNot(BlockStatus.done));
    });

    test('one run ticks one session only', () {
      final v = BlockResolver.resolve(plan, [
        steady('b', start.add(const Duration(hours: 7)), min: 90),
      ], now: start.add(const Duration(days: 1)));
      expect(v.weekDone, 1);
    });

    test('missed session is dropped, never crammed into the next week', () {
      // Week 1: only the key done. Week 2 now.
      final runs = [
        interval('a', start.add(const Duration(hours: 7)), key1.presetId!),
      ];
      final now = start.add(const Duration(days: 8));
      final v = BlockResolver.resolve(plan, runs, now: now);
      expect(v.currentWeek, 2);
      expect(v.weeks[0][1].status, BlockStatus.missed);
      expect(v.weeks[0][2].status, BlockStatus.missed);
      expect(
        v.weeks[1].where((s) => s.status != BlockStatus.missed),
        hasLength(3),
      );
      expect(v.weekTotal, 3);
      expect(v.shifts, 0);
    });

    test('too few days left: lowest priority is skipped, key kept', () {
      final p6 = build(IdentityLane.aerobic, 6);
      // Day 5 of week 1 (Sat) with nothing done: 2 days left (Sat, Sun).
      final v = BlockResolver.resolve(
        p6,
        [],
        now: start.add(const Duration(days: 5, hours: 8)),
      );
      final live = v.weeks[0].where((s) => s.status != BlockStatus.missed);
      expect(live, hasLength(2));
      expect(live.any((s) => s.session.role == BlockRole.key), isTrue);
      expect(live.any((s) => s.session.role == BlockRole.support), isTrue);
    });

    test('a week with nothing done shifts the block back, twice at most', () {
      var v = BlockResolver.resolve(
        plan,
        [],
        now: start.add(const Duration(days: 7)),
      );
      expect(v.shifts, 1);
      expect(v.currentWeek, 1);
      expect(v.weeks[0].first.date, DateTime(2026, 10, 12));
      v = BlockResolver.resolve(
        plan,
        [],
        now: start.add(const Duration(days: 28)),
      );
      expect(v.shifts, BlockPlanner.maxShifts);
    });

    test(
      'weekStarts and weekEnds keep earlier weeks real dates after a shift',
      () {
        // Week 1: Mon 5 Oct to Sun 11 Oct (4x4 on Tue 6 Oct).
        // Week 2: nothing in 12-18 Oct -> shifts to 19-25 Oct when viewed Tue 20 Oct.
        final v = BlockResolver.resolve(plan, [
          interval('a', DateTime(2026, 10, 6, 7), key1.presetId!),
        ], now: DateTime(2026, 10, 20, 10));
        expect(v.shifts, 1);
        expect(v.weekStarts, [
          DateTime(2026, 10, 5),
          DateTime(2026, 10, 19),
          DateTime(2026, 10, 26),
          DateTime(2026, 11, 2),
        ]);
        expect(v.weekEnds, [
          DateTime(2026, 10, 12),
          DateTime(2026, 10, 26),
          DateTime(2026, 11, 2),
          DateTime(2026, 11, 9),
        ]);
      },
    );

    test('a week with only a parkrun or a Cooper test is not empty', () {
      PlanRun other(PlanRunKind kind, int min, [String? template]) => PlanRun(
        id: 'x',
        start: start.add(const Duration(days: 5, hours: 8)),
        movingMs: min * 60000,
        distanceM: 5000,
        kind: kind,
        templateId: template,
      );
      BlockView after(PlanRun r) => BlockResolver.resolve(plan, [
        r,
      ], now: start.add(const Duration(days: 7)));
      for (final r in [
        other(PlanRunKind.intervals, 26, 'parkrun'),
        other(PlanRunKind.cooper, 12),
      ]) {
        final v = after(r);
        expect(v.shifts, 0, reason: r.kind.name);
        expect(v.currentWeek, 2, reason: r.kind.name);
        expect(v.weeks[0].every((s) => s.status == BlockStatus.missed), isTrue);
      }
      // Stopped after two minutes: still an empty week.
      expect(after(other(PlanRunKind.intervals, 2, 'parkrun')).shifts, 1);
    });

    test('block ends after week 4', () {
      final v = BlockResolver.resolve(
        plan,
        [],
        now: start.add(const Duration(days: 60)),
      );
      expect(v.currentWeek, isNull);
      expect(v.finished, isTrue);
      expect(v.next, isNull);
    });

    test('nothing left this week: next is next week, flagged', () {
      final runs = [
        interval('a', start.add(const Duration(hours: 7)), key1.presetId!),
        steady('b', start.add(const Duration(days: 1, hours: 7))),
        steady('c', start.add(const Duration(days: 2, hours: 7)), min: 80),
      ];
      final v = BlockResolver.resolve(
        plan,
        runs,
        now: start.add(const Duration(days: 3)),
      );
      expect(v.weekDone, 3);
      expect(v.next!.session.week, 2);
      expect(v.nextIsNextWeek, isTrue);
    });

    test('very hard steady run makes the next session easier', () {
      const vdot = 45.0;
      final th = BlockPaces.threshold(vdot)!;
      final runs = [
        steady(
          'hard',
          start.add(const Duration(hours: 7)),
          min: 35,
          pace: th * 0.97,
        ),
      ];
      final v = BlockResolver.resolve(
        plan,
        runs,
        now: start.add(const Duration(days: 1)),
        vdot: vdot,
      );
      expect(v.next!.softened, isTrue);
      expect(v.next!.session.kind, isNot(BlockKind.interval));
      expect(v.next!.session.reason, contains('very hard'));
    });

    test('an easy run does not soften anything', () {
      const vdot = 45.0;
      final th = BlockPaces.threshold(vdot)!;
      final runs = [
        steady('easy', start.add(const Duration(hours: 7)), pace: th * 1.25),
      ];
      final v = BlockResolver.resolve(
        plan,
        runs,
        now: start.add(const Duration(days: 1)),
        vdot: vdot,
      );
      expect(v.next!.softened, isFalse);
    });

    test('the test session is never softened away', () {
      const vdot = 45.0;
      final th = BlockPaces.threshold(vdot)!;
      final week4 = start.add(const Duration(days: 21));
      final v = BlockResolver.resolve(
        plan,
        [
          for (var w = 0; w < 3; w++)
            steady('w$w', start.add(Duration(days: 7 * w, hours: 7))),
          steady('hard', week4.add(const Duration(hours: 7)), pace: th * 0.97),
        ],
        now: week4.add(const Duration(days: 1)),
        vdot: vdot,
      );
      expect(v.next!.session.isTest, isTrue);
      expect(v.next!.softened, isFalse);
    });

    test('same inputs, same view', () {
      final a = BlockResolver.resolve(plan, [], now: start);
      final b = BlockResolver.resolve(plan, [], now: start);
      expect(
        [for (final s in a.all) '${s.session.id}${s.status}'],
        [for (final s in b.all) '${s.session.id}${s.status}'],
      );
    });
  });

  group('eased', () {
    // Monday weeks of 4: 4x4, easy 30, tempo, long 45.
    final plan = BlockPlanner.build(
      lane: IdentityLane.aerobic,
      perWeek: 4,
      start: start,
    );
    final easy = plan.sessions[1], long = plan.sessions[3];
    PlanRun run(String id, int day, int min, {bool plain = true}) => PlanRun(
      id: id,
      start: start.add(Duration(days: day, hours: 7)),
      movingMs: min * 60000,
      distanceM: min * 160.0,
      kind: PlanRunKind.other,
      plain: plain,
    );
    BlockView view(List<PlanRun> runs, {int day = 6}) => BlockResolver.resolve(
      plan,
      runs,
      now: start.add(Duration(days: day, hours: 20)),
    );
    BlockSessionState of(BlockView v, BlockSession s) =>
        v.all.firstWhere((st) => st.session.id == s.id);

    test('the plan these tests lean on', () {
      expect((easy.kind, easy.minutes), (BlockKind.easy, 30));
      expect((long.kind, long.minutes), (BlockKind.long, 45));
    });

    test('half the time counts as eased, 25 of 30 is done, less nothing', () {
      for (final (min, status, eased) in [
        (14, BlockStatus.planned, false),
        (15, BlockStatus.done, true),
        (20, BlockStatus.done, true),
        (24, BlockStatus.done, true),
        (25, BlockStatus.done, false),
      ]) {
        final st = of(view([run('a', 1, min)], day: 1), easy);
        expect((st.status, st.eased), (status, eased), reason: '$min min');
      }
    });

    test('it counts for the week and keeps the block where it is', () {
      final v = view([run('a', 1, 20)], day: 8);
      expect((v.doneCount, v.easedCount, v.shifts), (1, 1, 0));
    });

    test('a second easy run is not a short long run; a longer one is', () {
      final two = view([run('a', 1, 30), run('b', 5, 28)]);
      expect(of(two, long).status, isNot(BlockStatus.done));
      final longer = view([run('a', 1, 30), run('b', 5, 34)]);
      expect(of(longer, long).runId, 'b');
      expect(of(longer, long).eased, isTrue);
    });

    /// What a week of [mins] came to, whichever run ticked what.
    String result(List<int> mins, {BlockPlan? of}) {
      final v = BlockResolver.resolve(of ?? plan, [
        for (final (i, m) in mins.indexed) run('$i', i, m),
      ], now: start.add(const Duration(days: 6, hours: 20)));
      // Sorted: which of two equal easy sessions is the eased one is not a
      // difference.
      return ([
        for (final s in v.weeks.first)
          if (s.status == BlockStatus.done)
            '${s.session.kind.name}${s.eased ? ' eased' : ''}',
      ]..sort()).join(', ');
    }

    test('two runs count the same in either order', () {
      for (final mins in [
        [30, 34],
        [34, 30],
      ]) {
        expect(result(mins), 'easy, long eased', reason: '$mins');
      }
      expect(result([22, 30]), 'easy');
      expect(result([30, 22]), 'easy');
    });

    test('three runs count the same in every order', () {
      expect(result([24, 40, 34]), 'easy, long');
      final six = BlockPlanner.build(
        lane: IdentityLane.aerobic,
        perWeek: 6,
        start: start,
      );
      const sizes = [12, 16, 22, 26, 30, 34, 38, 50];
      for (final p in [plan, six]) {
        for (final a in sizes) {
          for (final b in sizes) {
            for (final c in sizes) {
              final want = result([a, b, c], of: p);
              for (final o in [
                [a, c, b],
                [b, a, c],
                [b, c, a],
                [c, a, b],
                [c, b, a],
              ]) {
                expect(result(o, of: p), want, reason: '$a $b $c as $o');
              }
            }
          }
        }
      }
    });

    test('a short run takes the session it is nearest to', () {
      final two = plan
          .withSession(easy.copyWith(minutes: 40))
          .withSession(
            plan.sessions[2].copyWith(
              kind: BlockKind.easy,
              minutes: 30,
              clearPreset: true,
            ),
          );
      final v = BlockResolver.resolve(two, [
        run('a', 1, 20),
      ], now: start.add(const Duration(days: 1, hours: 20)));
      final done = v.all.singleWhere((s) => s.status == BlockStatus.done);
      expect((done.session.minutes, done.eased), (30, true));
    });

    test('what the plan itself eased, done in full, is not called eased', () {
      var seen = 0;
      for (var m = 20; m <= 100; m += 5) {
        for (final s in [easy, long]) {
          final p = plan.withSession(s.copyWith(minutes: m));
          final before = start.add(const Duration(hours: 7));
          // A very hard run the day before eases the session that is next.
          final v = BlockResolver.resolve(
            p,
            [
              for (final (i, o) in p.sessions.take(4).indexed)
                if (o.id != s.id && o.presetId != null)
                  interval('x$i', before, o.presetId!),
              steady('hard', start.add(const Duration(days: 1)), pace: 200),
            ],
            now: start.add(const Duration(days: 1, hours: 20)),
            vdot: 45,
          );
          for (final st in v.all.where((x) => x.softened)) {
            final was = p.sessions.firstWhere((x) => x.id == st.session.id);
            if (was.kind == BlockKind.interval) continue;
            seen++;
            expect(
              EasedRun.shortOf(was, run('a', 1, st.session.minutes!)),
              isFalse,
              reason: '${was.kind.name} ${was.minutes}',
            );
          }
        }
      }
      expect(seen, greaterThan(10));
    });

    test('never a hard session, a test or a distance', () {
      final w4 = start.add(const Duration(days: 21));
      for (final lane in IdentityLane.values) {
        final p = build(lane, 6);
        for (final s in p.sessions) {
          if (s.kind == BlockKind.easy) continue;
          if (s.kind == BlockKind.long && !s.isTest) continue;
          final r = PlanRun(
            id: 'r',
            start: w4,
            movingMs: 60 * 60000,
            distanceM: 9000,
            kind: PlanRunKind.other,
            plain: true,
          );
          expect(EasedRun.counts(s, r, p.sessions), isFalse, reason: s.name);
          expect(EasedRun.shortOf(s, r), isFalse, reason: s.name);
        }
      }
    });

    test('a run with reps, laps, a goal or an event on it is not one', () {
      final v = view([run('a', 1, 20, plain: false)], day: 1);
      expect(of(v, easy).status, isNot(BlockStatus.done));
    });

    test(
      'non-plain steady runs keep old credit as eased below fullMinutes',
      () {
        // Easy 30: old 0.7 threshold = 21, fullMinutes = 25.
        for (final (min, status, eased) in [
          (20, BlockStatus.planned, false),
          (21, BlockStatus.done, true),
          (22, BlockStatus.done, true),
          (25, BlockStatus.done, false),
        ]) {
          final st = of(view([run('a', 1, min, plain: false)], day: 1), easy);
          expect(
            (st.status, st.eased),
            (status, eased),
            reason: 'easy $min min',
          );
        }
        // In a week with both a 21-min non-plain run and a 23-min plain run,
        // both are eased and the closer one wins.
        final both = view([
          run('laps', 1, 21, plain: false),
          run('free', 2, 23, plain: true),
        ]);
        expect((of(both, easy).runId, of(both, easy).eased), ('free', true));

        // Long 60: old 0.8 threshold = 48, fullMinutes = 50.
        final longPlan = plan.withSession(long.copyWith(minutes: 60));
        BlockSessionState longState(int min, {required bool plain}) {
          final v = BlockResolver.resolve(longPlan, [
            run('e', 1, 30),
            run('l', 5, min, plain: plain),
          ], now: start.add(const Duration(days: 6, hours: 20)));
          return of(v, long);
        }

        expect(longState(47, plain: false).status, isNot(BlockStatus.done));
        expect(longState(47, plain: false).eased, isFalse);
        expect(
          (longState(47, plain: true).status, longState(47, plain: true).eased),
          (BlockStatus.done, true),
        );
        expect(
          (
            longState(48, plain: false).status,
            longState(48, plain: false).eased,
          ),
          (BlockStatus.done, true),
        );
        expect(
          (
            longState(50, plain: false).status,
            longState(50, plain: false).eased,
          ),
          (BlockStatus.done, false),
        );
      },
    );

    test(
      'a long time session only counts with a run longer than every easy run',
      () {
        // Swapped Long shorter: Easy 30, Long 35. A 28-min run is <= 30.
        final swapped = plan.withSession(long.copyWith(minutes: 35));
        final v1 = BlockResolver.resolve(swapped, [
          run('a', 1, 28),
          run('b', 5, 28),
        ], now: start.add(const Duration(days: 6, hours: 20)));
        expect(of(v1, easy).status, BlockStatus.done);
        expect(of(v1, long).status, isNot(BlockStatus.done));

        // LONG block with typical 50, longest 50 -> Easy 50, Long 50.
        final longBlock = build(
          IdentityLane.long,
          3,
          b: const BlockBaseline(typicalRunMin: 50, longestRunMin: 50),
        );
        final w1Long = longBlock.sessions.firstWhere(
          (s) => s.week == 1 && s.kind == BlockKind.long,
        );
        final v40 = BlockResolver.resolve(longBlock, [
          run('a', 1, 40),
        ], now: start.add(const Duration(days: 6, hours: 20)));
        expect(of(v40, w1Long).status, isNot(BlockStatus.done));
        final v50 = BlockResolver.resolve(longBlock, [
          run('a', 1, 50),
        ], now: start.add(const Duration(days: 6, hours: 20)));
        expect(of(v50, w1Long).status, isNot(BlockStatus.done));
        final v51 = BlockResolver.resolve(longBlock, [
          run('a', 1, 51),
        ], now: start.add(const Duration(days: 6, hours: 20)));
        expect(
          (of(v51, w1Long).status, of(v51, w1Long).eased),
          (BlockStatus.done, false),
        );
      },
    );

    test('best-fit score is full only from fullMinutes, lower below it', () {
      // Easy 40 (full 30) and Easy 30 (full 25) with 24 min and 28 min:
      // 28 -> Easy 30 (DONE) + 24 -> Easy 40 (EASED) beats both eased.
      final twoEasy = plan
          .withSession(easy.copyWith(minutes: 40))
          .withSession(
            plan.sessions[2].copyWith(
              kind: BlockKind.easy,
              minutes: 30,
              clearPreset: true,
            ),
          );
      final v = BlockResolver.resolve(twoEasy, [
        run('a', 1, 24),
        run('b', 3, 28),
      ], now: start.add(const Duration(days: 6, hours: 20)));
      final e40 = v.all.firstWhere((s) => s.session.id == easy.id);
      final e30 = v.all.firstWhere((s) => s.session.id == plan.sessions[2].id);
      expect((e30.runId, e30.eased), ('b', false));
      expect((e40.runId, e40.eased), ('a', true));

      // Full 35-min run on Long 45 (fullMinutes = 35) beats Easy 30.
      final fullLong = view([run('a', 1, 35)]);
      expect(
        (of(fullLong, long).runId, of(fullLong, long).eased),
        ('a', false),
      );
      expect(of(fullLong, easy).status, isNot(BlockStatus.done));

      // Easy 15 (light week of typical 20) still enforces minMinutes = 15.
      final light = build(
        IdentityLane.aerobic,
        3,
        b: const BlockBaseline(typicalRunMin: 20),
      );
      final e15 = light.sessions.firstWhere(
        (s) => s.week == 4 && s.kind == BlockKind.easy,
      );
      expect(e15.minutes, 15);
      expect(EasedRun.fullMinutes(e15), 15);
      final w4 = start.add(const Duration(days: 21));
      final v14 = BlockResolver.resolve(light, [
        for (var w = 0; w < 3; w++)
          steady('w$w', start.add(Duration(days: 7 * w, hours: 7)), min: 25),
        PlanRun(
          id: 'short',
          start: w4.add(const Duration(hours: 7)),
          movingMs: 14 * 60000,
          distanceM: 2200,
          kind: PlanRunKind.other,
          plain: true,
        ),
      ], now: w4.add(const Duration(days: 2)));
      expect(of(v14, e15).status, isNot(BlockStatus.done));
    });

    test('easedCounts false uses legacy matching and never marks eased', () {
      final raw = plan.toJson()..remove('easedCounts');
      final legacy = BlockPlan.tryParse(raw)!;
      expect(legacy.easedCounts, isFalse);

      // 20-min plain run: does not tick Easy 30 and shifts the block.
      final v20 = BlockResolver.resolve(legacy, [
        run('a', 1, 20),
      ], now: start.add(const Duration(days: 8, hours: 10)));
      expect((v20.doneCount, v20.easedCount, v20.shifts), (0, 0, 1));

      // 22-min run: ticks Easy 30 as DONE, never eased.
      final v22 = BlockResolver.resolve(legacy, [
        run('a', 1, 22),
      ], now: start.add(const Duration(days: 6, hours: 20)));
      expect(
        (of(v22, easy).status, of(v22, easy).eased),
        (BlockStatus.done, false),
      );
    });

    test(
      'EasedRun limits match the resolver one minute below and at each limit',
      () {
        final two = build(IdentityLane.aerobic, 2);
        for (final (kind, sizes) in [
          (BlockKind.easy, [15, 20, 25, 30, 35, 40, 60]),
          (BlockKind.long, [15, 30, 35, 40, 45, 50, 60, 90]),
        ]) {
          for (final minutes in sizes) {
            final label = '${kind.name} $minutes';
            final s = two.sessions[1].copyWith(kind: kind, minutes: minutes);
            final p = two.withSession(s);
            final plainFrom = EasedRun.plainFrom(s)!;
            final otherFrom = EasedRun.otherFrom(s)!;
            final full = EasedRun.fullMinutes(s)!;

            expect(plainFrom, greaterThanOrEqualTo(15), reason: label);
            expect(otherFrom, greaterThanOrEqualTo(plainFrom), reason: label);
            expect(otherFrom, lessThanOrEqualTo(full), reason: label);

            BlockSessionState at(int min, {required bool plain}) {
              final v = BlockResolver.resolve(p, [
                run('r', 1, min, plain: plain),
              ], now: start.add(const Duration(days: 2, hours: 10)));
              return of(v, s);
            }

            expect(
              at(plainFrom - 1, plain: true).status,
              isNot(BlockStatus.done),
              reason: '$label plain ${plainFrom - 1}',
            );
            expect(
              (
                at(plainFrom, plain: true).status,
                at(plainFrom, plain: true).eased,
              ),
              (BlockStatus.done, plainFrom < full),
              reason: '$label plain $plainFrom',
            );
            expect(
              at(otherFrom - 1, plain: false).status,
              isNot(BlockStatus.done),
              reason: '$label other ${otherFrom - 1}',
            );
            expect(
              (
                at(otherFrom, plain: false).status,
                at(otherFrom, plain: false).eased,
              ),
              (BlockStatus.done, otherFrom < full),
              reason: '$label other $otherFrom',
            );
            expect(
              (at(full, plain: true).status, at(full, plain: true).eased),
              (BlockStatus.done, false),
              reason: '$label plain $full',
            );
            expect(
              (at(full, plain: false).status, at(full, plain: false).eased),
              (BlockStatus.done, false),
              reason: '$label other $full',
            );
            if (plainFrom < full) {
              expect(
                (
                  at(full - 1, plain: true).status,
                  at(full - 1, plain: true).eased,
                ),
                (BlockStatus.done, true),
                reason: '$label plain ${full - 1}',
              );
            }
          }
        }
      },
    );

    test(
      'zero or negative planned minutes has no eased form and never crashes',
      () {
        final two = build(IdentityLane.aerobic, 2);
        for (final kind in [BlockKind.easy, BlockKind.long]) {
          for (final minutes in [0, -10]) {
            final s = two.sessions[1].copyWith(kind: kind, minutes: minutes);
            final p = two.withSession(s);
            expect(EasedRun.fullMinutes(s), isNull, reason: '$kind $minutes');
            expect(EasedRun.plainFrom(s), isNull, reason: '$kind $minutes');
            expect(EasedRun.otherFrom(s), isNull, reason: '$kind $minutes');
            for (final plain in [true, false]) {
              for (final ms in [1000, 30 * 60000]) {
                final r = PlanRun(
                  id: 'r',
                  start: start.add(const Duration(days: 1, hours: 7)),
                  movingMs: ms,
                  distanceM: 5000,
                  kind: PlanRunKind.other,
                  plain: plain,
                );
                expect(EasedRun.shortOf(s, r), isFalse);
                expect(EasedRun.counts(s, r, p.sessions), isFalse);
                final v = BlockResolver.resolve(p, [
                  r,
                ], now: start.add(const Duration(days: 2, hours: 10)));
                expect(of(v, s).status, isNot(BlockStatus.done));
                expect(of(v, s).eased, isFalse);
              }
            }
          }
        }
      },
    );

    test(
      'negative or zero moving time does not crash and counts for nothing',
      () {
        final mid = build(IdentityLane.mid, 3);
        final longPlan = build(IdentityLane.long, 3);
        final p6 = build(IdentityLane.aerobic, 6);
        final w4 = start.add(const Duration(days: 21));
        final goalTest = mid.sessions.firstWhere((s) => s.isTest);
        final longTest = longPlan.sessions.firstWhere((s) => s.isTest);
        expect(goalTest.kind, BlockKind.goal);
        expect(longTest.minDistanceM, BlockPlanner.longTestM);

        for (final ms in [-1000, 0]) {
          final badGoal = PlanRun(
            id: 'bad-goal',
            start: w4.add(const Duration(hours: 7)),
            movingMs: ms,
            distanceM: 5500,
            kind: PlanRunKind.other,
            plain: true,
          );
          expect(EasedRun.shortOf(goalTest, badGoal), isFalse);
          expect(EasedRun.counts(goalTest, badGoal, mid.sessions), isFalse);

          final vMid = BlockResolver.resolve(mid, [
            for (var w = 0; w < 3; w++)
              interval(
                'k$w',
                start.add(Duration(days: 7 * w, hours: 7)),
                '1km-repeats',
              ),
            badGoal,
          ], now: w4.add(const Duration(days: 2)));
          expect(of(vMid, goalTest).status, isNot(BlockStatus.done));

          // Does not tick a 15 km test.
          final badLongTest = PlanRun(
            id: 'bad-15k',
            start: w4.add(const Duration(hours: 7)),
            movingMs: ms,
            distanceM: 16000,
            kind: PlanRunKind.other,
            plain: true,
          );
          expect(EasedRun.shortOf(longTest, badLongTest), isFalse);
          expect(
            EasedRun.counts(longTest, badLongTest, longPlan.sessions),
            isFalse,
          );
          final vLong = BlockResolver.resolve(longPlan, [
            for (var w = 0; w < 3; w++)
              steady(
                'l$w',
                start.add(Duration(days: 7 * w, hours: 7)),
                min: 70,
              ),
            badLongTest,
          ], now: w4.add(const Duration(days: 2)));
          expect(of(vLong, longTest).status, isNot(BlockStatus.done));

          // Does not drop a session today (Sunday of a 6-run week: 1 day left).
          final sunday = start.add(const Duration(days: 6, hours: 10));
          final badToday = PlanRun(
            id: 'bad-today',
            start: start.add(const Duration(days: 6, hours: 7)),
            movingMs: ms,
            distanceM: 5000,
            kind: PlanRunKind.other,
            plain: true,
          );
          final vToday = BlockResolver.resolve(p6, [badToday], now: sunday);
          expect(vToday.weekTotal, 1, reason: 'ms=$ms');
          expect(vToday.weeks[0][0].status, BlockStatus.next, reason: 'ms=$ms');

          // Does not stop an empty week from moving the block.
          for (final badWeek in [
            PlanRun(
              id: 'bad-steady-w1',
              start: start.add(const Duration(days: 1, hours: 7)),
              movingMs: ms,
              distanceM: 16000,
              kind: PlanRunKind.other,
              plain: true,
            ),
            PlanRun(
              id: 'bad-parkrun-w1',
              start: start.add(const Duration(days: 5, hours: 8)),
              movingMs: ms,
              distanceM: 5000,
              kind: PlanRunKind.intervals,
              templateId: 'parkrun',
            ),
            PlanRun(
              id: 'bad-cooper-w1',
              start: start.add(const Duration(days: 5, hours: 8)),
              movingMs: ms,
              distanceM: 3000,
              kind: PlanRunKind.cooper,
            ),
          ]) {
            final vShift = BlockResolver.resolve(plan, [
              badWeek,
            ], now: start.add(const Duration(days: 8, hours: 10)));
            expect(
              (vShift.shifts, vShift.doneCount),
              (1, 0),
              reason: '${badWeek.id} ms=$ms',
            );
          }

          final badInterval = PlanRun(
            id: 'bad-int',
            start: start.add(const Duration(hours: 7)),
            movingMs: ms,
            distanceM: 6000,
            kind: PlanRunKind.intervals,
            templateId: SessionSpec.norwegian4x4Id,
          );
          final badSteady = PlanRun(
            id: 'bad-steady',
            start: start.add(const Duration(days: 1, hours: 7)),
            movingMs: ms,
            distanceM: 16000,
            kind: PlanRunKind.other,
            plain: true,
          );
          final v = view([badInterval, badSteady]);
          expect(v.doneCount, 0);
        }
      },
    );

    test('a better run takes the session, the shorter one steps aside', () {
      final v = view([run('a', 1, 18), run('b', 2, 30)]);
      expect(of(v, easy).runId, 'b');
      expect(of(v, easy).eased, isFalse);
      expect(v.doneCount, 1);
    });

    test('today\'s numbers do not move a tick', () {
      final runs = [run('a', 1, 20), run('b', 5, 34)];
      Object ticks(BlockView v) => [
        for (final s in v.all) '${s.session.id} ${s.runId} ${s.eased}',
      ];
      final now = start.add(const Duration(days: 6, hours: 20));
      final want = ticks(BlockResolver.resolve(plan, runs, now: now));
      for (final vdot in [null, 35.0, 60.0]) {
        for (final day in [6, 9, 20]) {
          final v = BlockResolver.resolve(
            plan,
            runs,
            now: start.add(Duration(days: day, hours: 20)),
            vdot: vdot,
          );
          expect(ticks(v), want, reason: '$vdot, day $day');
        }
      }
    });
  });

  group('swap', () {
    test('interval alternatives keep the slot and are marked swapped', () {
      final s = build(IdentityLane.aerobic, 3).sessions.first;
      final alts = BlockPlanner.alternatives(s);
      expect(alts, isNotEmpty);
      expect(alts.every((a) => a.id == s.id && a.week == s.week), isTrue);
      expect(alts.every((a) => a.swapped), isTrue);
      expect(alts.any((a) => a.presetId == s.presetId), isFalse);
    });

    test('the test cannot be swapped', () {
      final t = build(IdentityLane.mid, 3).sessions.firstWhere((s) => s.isTest);
      expect(BlockPlanner.alternatives(t), isEmpty);
    });
  });

  group('Monday weeks', () {
    final thu = DateTime(2026, 10, 8);
    BlockPlan fromThu(int n) =>
        BlockPlanner.build(lane: IdentityLane.aerobic, perWeek: n, start: thu);

    test('week 1 runs to Sunday, the rest Monday to Sunday', () {
      expect(BlockPlanner.firstMonday(thu), DateTime(2026, 10, 12));
      expect(
        BlockPlanner.firstMonday(DateTime(2026, 10, 12)),
        DateTime(2026, 10, 19),
      );
      expect(BlockPlanner.weekStart(thu, 1, 0), thu);
      expect(BlockPlanner.weekEnd(thu, 1, 0), DateTime(2026, 10, 12));
      expect(BlockPlanner.weekStart(thu, 2, 0), DateTime(2026, 10, 12));
      expect(BlockPlanner.weekEnd(thu, 4, 0), DateTime(2026, 11, 2));
      expect(BlockPlanner.weekStart(thu, 2, 1), DateTime(2026, 10, 19));
    });

    test('a short first week scales its sessions, one a day at most', () {
      int inWeek1(BlockPlan p) => p.sessions.where((s) => s.week == 1).length;
      expect(inWeek1(fromThu(4)), 2); // 4 days of 7
      expect(inWeek1(fromThu(6)), 3);
      expect(inWeek1(fromThu(2)), 1);
      expect(
        inWeek1(
          BlockPlanner.build(
            lane: IdentityLane.mid,
            perWeek: 5,
            start: DateTime(2026, 10, 10),
          ),
        ),
        1,
      ); // Saturday
      expect(
        inWeek1(
          BlockPlanner.build(
            lane: IdentityLane.mid,
            perWeek: 5,
            start: DateTime(2026, 10, 5),
          ),
        ),
        5,
      );
      final p = fromThu(4);
      expect(p.sessions.where((s) => s.week == 2), hasLength(4));
      expect(
        p.sessions.where((s) => s.week == 1).every((s) => s.dayOffset < 4),
        isTrue,
      );
    });

    test('a Sunday run ticks week 1, a Monday run week 2', () {
      final p = fromThu(3);
      final sun = steady('sun', DateTime(2026, 10, 11, 18), min: 50);
      final mon = steady('mon', DateTime(2026, 10, 12, 7), min: 50);
      final v = BlockResolver.resolve(p, [
        sun,
        mon,
      ], now: DateTime(2026, 10, 12, 20));
      expect(
        v.weeks[0].where((s) => s.status == BlockStatus.done),
        hasLength(1),
      );
      expect(
        v.weeks[1].where((s) => s.status == BlockStatus.done),
        hasLength(1),
      );
      expect(v.currentWeek, 2);
    });

    test(
      'week 1 over on Monday: unfinished sessions are missed, not carried',
      () {
        final p = fromThu(4);
        final v = BlockResolver.resolve(p, [
          steady('a', DateTime(2026, 10, 8, 7), min: 50),
        ], now: DateTime(2026, 10, 12, 8));
        expect(
          v.weeks[0].where((s) => s.status == BlockStatus.missed),
          hasLength(1),
        );
        expect(v.currentWeek, 2);
      },
    );
  });

  group('reason text matches the clamped reps', () {
    test('every interval reason names the reps it really has', () {
      for (final lane in IdentityLane.values) {
        final p = build(lane, 2);
        for (final s in p.sessions) {
          final m = RegExp(r'session of the week: (\d+) reps')
              .firstMatch(s.reason);
          if (m != null) expect(int.parse(m.group(1)!), s.reps);
        }
      }
    });
  });

  group('paces', () {
    test('faster runners get faster targets, hard work faster than easy', () {
      final slow = BlockPaces.threshold(35)!;
      final fast = BlockPaces.threshold(55)!;
      expect(fast, lessThan(slow));
      final plan = build(IdentityLane.speed, 3);
      final easy = plan.sessions.firstWhere((s) => s.kind == BlockKind.easy);
      final rep = plan.sessions.firstWhere((s) => s.presetId == '400s');
      expect(
        BlockPaces.target(rep, 45)!,
        lessThan(BlockPaces.target(easy, 45)!),
      );
      expect(BlockPaces.target(easy, null), isNull);
    });

    test('threshold of VDOT 50 is near 4:00 per km', () {
      expect(BlockPaces.threshold(50)!, inInclusiveRange(235, 255));
    });

    test('no threshold: no pace, never a crash', () {
      final easy = build(
        IdentityLane.aerobic,
        3,
      ).sessions.firstWhere((s) => s.kind == BlockKind.easy);
      expect(BlockPaces.target(easy, double.nan), isNull);
      expect(BlockPaces.target(easy, 0), isNull);
    });

    test('median vdot ignores junk', () {
      expect(BlockPaces.medianVdot([40, 50, double.nan, 0]), 45);
      expect(BlockPaces.medianVdot([]), isNull);
    });
  });
}
