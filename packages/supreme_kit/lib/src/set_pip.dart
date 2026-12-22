import 'package:flutter/material.dart';

import 'icon.dart';
import 'icons.g.dart';
import 'look.dart';

enum SetPipState {
  /// Still to come: its number, quiet.
  todo,

  /// The set being done: its number in an outline.
  now,

  /// The set just logged: filled, a check with one lit lane.
  logged,

  /// An earlier set: a quiet check.
  done,
}

/// One set in a row of them. When it turns [SetPipState.logged] the fill and
/// the check are there whole in one frame, and the check's inner lane runs
/// one lap and stays lit.
class SetPip extends StatefulWidget {
  const SetPip({
    super.key,
    required this.number,
    required this.state,
    this.look,
    this.semanticLabel,
  });

  final int number;
  final SetPipState state;
  final KitLook? look;

  /// Null reads "Set 3, current" and the like.
  final String? semanticLabel;

  @override
  State<SetPip> createState() => _SetPipState();
}

class _SetPipState extends State<SetPip> {
  /// Logged while on screen, not found logged when first built.
  bool _fresh = false;

  @override
  void didUpdateWidget(SetPip old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      _fresh = widget.state == SetPipState.logged;
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look ?? KitLook.of(context);
    final state = widget.state;
    final logged = state == SetPipState.logged;
    final checked = logged || state == SetPipState.done;
    final words = switch (state) {
      SetPipState.todo => 'Set ${widget.number}',
      SetPipState.now => 'Set ${widget.number}, current',
      SetPipState.logged || SetPipState.done => 'Set ${widget.number}, done',
    };
    return Semantics(
      container: true,
      label: widget.semanticLabel ?? words,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: logged
              ? look.ink
              : state == SetPipState.now
              ? null
              : look.quietFill,
          border: state == SetPipState.now
              ? Border.all(color: look.ink, width: 2)
              : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            heightFactor: 1,
            child: checked
                ? SupremeIconLap(
                    SupremeIcons.check,
                    key: ValueKey(logged),
                    on: logged,
                    lapOnMount: _fresh,
                    size: 24,
                    color: logged ? look.onInk : look.ink,
                    accent: look.lapOuter,
                  )
                : Text('${widget.number}', style: look.displayAt(22)),
          ),
        ),
      ),
    );
  }
}
