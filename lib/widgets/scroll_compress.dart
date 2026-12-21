/// Scroll-linked header compression and hero parallax (Design-10x U5).
///
/// One [ScrollCompress] holds a screen's vertical scroll offset. The app bar
/// title and the hero read it through a [ValueListenableBuilder] around a
/// [Transform], inside a [RepaintBoundary]: the slot keeps its height, so
/// nothing is laid out per frame. Reduced motion: the readers draw nothing
/// extra (no scale, no shift).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The scroll offset (dp, never negative) of the nearest vertical scrollable
/// under a [ScrollCompressListener].
class ScrollCompress extends ValueNotifier<double> {
  ScrollCompress() : super(0);

  /// The title is fully compressed after this much scroll.
  static const double range = 64;

  /// The title's smallest scale.
  static const double minTitleScale = 0.72;

  /// Hero text follows the finger at this fraction, up to [maxParallax] dp.
  static const double parallaxFactor = 0.15;
  static const double maxParallax = 12;

  static double progressOf(double offset) =>
      (offset / range).clamp(0.0, 1.0).toDouble();

  static double titleScaleOf(double offset) =>
      1 - (1 - minTitleScale) * progressOf(offset);

  static double parallaxOf(double offset) =>
      math.min(math.max(offset, 0) * parallaxFactor, maxParallax);

  double get progress => progressOf(value);

  /// A [ScrollController] for a list that feeds this notifier (no wrapper
  /// widget needed). The caller owns and disposes it.
  ScrollController follow() {
    final c = ScrollController();
    c.addListener(() {
      if (c.hasClients) value = math.max(0, c.offset);
    });
    return c;
  }
}

/// Feeds a [ScrollCompress] from the vertical scrolling beneath it.
class ScrollCompressListener extends StatelessWidget {
  const ScrollCompressListener({
    super.key,
    required this.controller,
    required this.child,
  });

  final ScrollCompress controller;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (n) {
          // Only the screen's own list (depth 0), only vertical, and only
          // movement: metrics notifications arrive during layout.
          if (n.depth == 0 &&
              n.metrics.axis == Axis.vertical &&
              (n is ScrollUpdateNotification || n is ScrollEndNotification)) {
            controller.value = math.max(0, n.metrics.pixels);
          }
          return false;
        },
        child: child,
      );
}

/// Scales [child] down from its left edge as the screen scrolls.
class CompressedTitle extends StatelessWidget {
  const CompressedTitle({super.key, required this.scroll, required this.child});

  final ScrollCompress scroll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: scroll,
        child: child,
        builder: (context, offset, child) => Transform.scale(
          key: const ValueKey('compress-title'),
          scale: ScrollCompress.titleScaleOf(offset),
          alignment: Alignment.centerLeft,
          child: child,
        ),
      ),
    );
  }
}

/// Shifts [child] down by a fraction of the scroll, so it trails the page.
class ScrollParallax extends StatelessWidget {
  const ScrollParallax({super.key, required this.scroll, required this.child});

  final ScrollCompress scroll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: scroll,
        child: child,
        builder: (context, offset, child) => Transform.translate(
          key: const ValueKey('scroll-parallax'),
          offset: Offset(0, ScrollCompress.parallaxOf(offset)),
          child: child,
        ),
      ),
    );
  }
}
