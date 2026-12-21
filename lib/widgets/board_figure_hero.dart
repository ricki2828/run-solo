/// The PB figure's flight from a Boards card into the board detail hero
/// (Design-10x U3). One tag per board; the figure scales between the card's
/// 44 and the hero's 96 by a [FittedBox] around the destination's text, so it
/// is never re-laid out mid-flight.
library;

import 'package:flutter/material.dart';

String boardFigureTag(String boardKey) => 'board-pb-$boardKey';

class BoardFigureHero extends StatelessWidget {
  const BoardFigureHero({
    super.key,
    required this.boardKey,
    required this.child,
  });

  final String boardKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => Hero(
    tag: boardFigureTag(boardKey),
    // The destination's figure flies (the detail's on a push, the card's on
    // a pop), so the flight lands on exactly what stays on screen.
    flightShuttleBuilder: (_, _, _, _, toContext) {
      final hero = toContext.widget as Hero;
      return Material(
        type: MaterialType.transparency,
        child: FittedBox(
          fit: BoxFit.contain,
          alignment: Alignment.centerLeft,
          child: hero.child,
        ),
      );
    },
    child: child,
  );
}
