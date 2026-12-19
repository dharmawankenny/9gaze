// Solid navy surfaces for sheets, docks, and text fields.
//
// Fills stay opaque so labels stay readable. The rim is the
// only border: inputs inside do not draw one of their own.

import 'package:flutter/material.dart';

import 'package:kensa_9gaze/app/theme.dart';

/// Navy panel with a specular rim.
class GlassPanel extends StatefulWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(kRadiusXl)),
    this.padding,
    this.margin,
    this.sheet = false,
    this.highlightOnFocus = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// Sheets use a tinted top edge instead of a full rim.
  final bool sheet;

  /// Turns the rim cobalt while a field inside has focus.
  final bool highlightOnFocus;

  @override
  State<GlassPanel> createState() => _GlassPanelState();
}

class _GlassPanelState extends State<GlassPanel> {
  bool _focused = false;

  void _handleFocus(bool focused) {
    if (!widget.highlightOnFocus || _focused == focused) return;
    setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final border = widget.sheet && !_focused
        ? const Border(top: AppTheme.buttonSide)
        : Border.all(color: _focused ? kAccentBlue : kRim);
    Widget panel = DecoratedBox(
      decoration: BoxDecoration(
        color: widget.sheet ? kGlassSheet : kGlassCard,
        borderRadius: widget.borderRadius,
        border: border,
      ),
      child: widget.padding == null
          ? widget.child
          : Padding(padding: widget.padding!, child: widget.child),
    );
    panel = ClipRRect(borderRadius: widget.borderRadius, child: panel);
    if (widget.highlightOnFocus) {
      panel = Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: _handleFocus,
        child: panel,
      );
    }
    if (widget.margin == null) return panel;
    return Padding(padding: widget.margin!, child: panel);
  }
}

/// Field frame. The rim lives here, not on the [TextField].
class RimField extends StatefulWidget {
  const RimField({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.padding,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;

  @override
  State<RimField> createState() => _RimFieldState();
}

class _RimFieldState extends State<RimField> {
  bool _focused = false;

  void _handleFocus(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _handleFocus,
      child: AnimatedContainer(
        duration: kMotionState,
        curve: kCurveState,
        padding: widget.padding,
        decoration: BoxDecoration(
          color: kGlassCard,
          borderRadius: widget.borderRadius,
          border: Border.all(color: _focused ? kAccentBlue : kRim),
        ),
        child: widget.child,
      ),
    );
  }
}
