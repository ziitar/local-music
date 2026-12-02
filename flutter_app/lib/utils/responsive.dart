import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Window size classes derived from available layout width.
enum WindowWidthClass { compact, medium, expanded }

/// Responsive metrics and adaptive scaling helpers derived from window or box dimensions.
class AppResponsive {
  final double width;
  final double height;

  const AppResponsive({required this.width, required this.height});

  /// Creates [AppResponsive] from the current [MediaQuery] window size.
  factory AppResponsive.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return AppResponsive(width: size.width, height: size.height);
  }

  /// Creates [AppResponsive] from [LayoutBuilder] constraints.
  factory AppResponsive.fromConstraints(BoxConstraints constraints) {
    return AppResponsive(
      width: constraints.maxWidth.isFinite ? constraints.maxWidth : 800,
      height: constraints.maxHeight.isFinite ? constraints.maxHeight : 600,
    );
  }

  WindowWidthClass get widthClass {
    if (width >= 1040) return WindowWidthClass.expanded;
    if (width >= 600) return WindowWidthClass.medium;
    return WindowWidthClass.compact;
  }

  bool get isCompact => width < 600;
  bool get isMedium => width >= 600 && width < 1040;
  bool get isExpanded => width >= 1040;
  bool get isWide => width >= 600;
  bool get isVeryNarrow => width < 380;
  bool get isShort => height < 520;

  /// Smoothly scales UI spacing, icons, and text on large/ultra-wide car screens
  /// while reverting to 1.0 in compact or short split-screen windows.
  double get uiScale {
    if (width < 600 || height < 460) return 1.0;
    final wFactor = ((width - 600) / 800).clamp(0.0, 1.0);
    final hFactor = ((height - 460) / 340).clamp(0.0, 1.0);
    return 1.0 + 0.22 * math.min(wFactor, hFactor);
  }

  /// Milder text scale multiplier applied globally via [MediaQuery].
  double get textScale {
    if (width < 640 || height < 480) return 1.0;
    final wFactor = ((width - 640) / 760).clamp(0.0, 1.0);
    final hFactor = ((height - 480) / 320).clamp(0.0, 1.0);
    return 1.0 + 0.16 * math.min(wFactor, hFactor);
  }

  /// Scales a base dimension by [uiScale].
  double scale(double base) => base * uiScale;

  /// Standard horizontal/outer padding adapted to available space.
  double get pagePadding {
    if (isVeryNarrow) return 12;
    if (isCompact) return 16;
    if (isMedium) return 20;
    return 24;
  }

  /// Adaptive maximum cross-axis extent for card grids (albums, playlists, etc.).
  double get cardGridMaxExtent {
    if (isExpanded) return 230;
    if (isMedium) return 200;
    return 175;
  }

  /// Adaptive maximum cross-axis extent for wide song/artist grids.
  double get listGridMaxExtent {
    if (width >= 1200) return 440;
    return 400;
  }

  /// Maximum comfortable width for single-column reading/settings content.
  double get readableMaxWidth => 860;
}
