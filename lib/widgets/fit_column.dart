import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A full-height [Column] that never runs over its box. Its flexible children
/// give up their room first; only when the fixed ones alone are too tall is
/// the whole column laid out larger and drawn smaller, by just enough to fit.
/// It still spans the full width: to the reader the text setting is turned
/// down a little (a run screen at text size 1.3 on a short phone).
class FitColumn extends SingleChildRenderObjectWidget {
  FitColumn({super.key, required List<Widget> children})
    : super(
        child: _MeasuredColumn(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );

  @override
  RenderObject createRenderObject(BuildContext context) => RenderFitColumn();
}

/// A [Column] that says how tall its fixed children came out.
class _MeasuredColumn extends Column {
  const _MeasuredColumn({super.crossAxisAlignment, super.children});

  @override
  RenderFlex createRenderObject(BuildContext context) => _RenderMeasuredColumn(
    direction: direction,
    mainAxisAlignment: mainAxisAlignment,
    mainAxisSize: mainAxisSize,
    crossAxisAlignment: crossAxisAlignment,
    textDirection: getEffectiveTextDirection(context),
    verticalDirection: verticalDirection,
  );
}

class _RenderMeasuredColumn extends RenderFlex {
  _RenderMeasuredColumn({
    super.direction,
    super.mainAxisAlignment,
    super.mainAxisSize,
    super.crossAxisAlignment,
    super.textDirection,
    super.verticalDirection,
  });

  /// The height the children that do not flex took in the last layout.
  double fixedHeight = 0;

  @override
  void performLayout() {
    super.performLayout();
    fixedHeight = 0;
    var c = firstChild;
    while (c != null) {
      final data = c.parentData! as FlexParentData;
      if ((data.flex ?? 0) == 0) fixedHeight += c.size.height;
      c = data.nextSibling;
    }
  }
}

class RenderFitColumn extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  double _scale = 1;

  /// How much smaller the column is drawn; 1 when it fits as it is.
  double get scale => _scale;

  @override
  void performLayout() {
    size = constraints.biggest;
    _scale = 1;
    final column = child as _RenderMeasuredColumn?;
    if (column == null) return;
    // A wider column can make a figure that was held back by its width taller
    // again, so it takes a few steps; each one only shrinks.
    for (var i = 0; i < 8; i++) {
      final room = size.height / _scale;
      // Not tight: a tight child would lay itself out alone when a figure
      // changes, and this would not hear that it no longer fits.
      column.layout(
        BoxConstraints(
          minWidth: size.width / _scale,
          maxWidth: size.width / _scale,
          maxHeight: room,
        ),
        parentUsesSize: true,
      );
      final fixed = column.fixedHeight;
      if (fixed <= room + 0.01 || room <= 0) return;
      _scale *= room / fixed * 0.998;
    }
  }

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    final column = child;
    if (column == null) return;
    if (_scale == 1) {
      layer = null;
      context.paintChild(column, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (context, offset) => context.paintChild(column, offset),
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_transform);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      child != null &&
      result.addWithPaintTransform(
        transform: _transform,
        position: position,
        hitTest: (result, position) =>
            child!.hitTest(result, position: position),
      );
}
