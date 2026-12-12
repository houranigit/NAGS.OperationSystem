import 'dart:async';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

class SectionIndex extends StatefulWidget {
  const SectionIndex({
    super.key,
    required this.letters,
    required this.height,
    required this.onJump,
    this.hitTargetKey,
  });

  final List<String> letters;
  final double height;
  final ValueChanged<String> onJump;
  final Key? hitTargetKey;

  @override
  State<SectionIndex> createState() => _SectionIndexState();
}

class _SectionIndexState extends State<SectionIndex> {
  int? _pointer;
  String? _activeLetter;

  void _follow(double dy) {
    final index = (dy / widget.height * widget.letters.length).floor().clamp(
      0,
      widget.letters.length - 1,
    );
    final letter = widget.letters[index];
    if (_activeLetter == letter) return;
    setState(() => _activeLetter = letter);
    unawaited(HapticFeedback.selectionClick());
    widget.onJump(letter);
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    setState(() => _activeLetter = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final activeIndex = widget.letters.indexOf(_activeLetter ?? '');
    final rowHeight = widget.height / widget.letters.length;
    // The labeled section button provides a full-size keyboard and screen reader
    // alternative to the compact touch scrubber.
    return ExcludeSemantics(
      child: SizedBox(
        width: 48,
        height: widget.height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Listener(
                key: widget.hitTargetKey,
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) {
                  if (_pointer != null) return;
                  _pointer = event.pointer;
                  _follow(event.localPosition.dy);
                },
                onPointerMove: (event) {
                  if (event.pointer == _pointer) {
                    _follow(event.localPosition.dy);
                  }
                },
                onPointerUp: _release,
                onPointerCancel: _release,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      for (final letter in widget.letters)
                        Expanded(
                          child: Center(
                            child: Text(
                              letter,
                              maxLines: 1,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurface,
                                fontWeight: _activeLetter == letter
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (activeIndex >= 0)
              PositionedDirectional(
                end: 52,
                top: ((activeIndex + .5) * rowHeight - 24).clamp(
                  0.0,
                  widget.height - 48,
                ),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.inverseSurface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SizedBox.square(
                      dimension: 48,
                      child: Center(
                        child: Text(
                          widget.letters[activeIndex],
                          maxLines: 1,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: colors.onInverseSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
