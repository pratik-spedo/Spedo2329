import 'package:flutter/material.dart';

/// Shared visual language for Spedo's photo and video workstations.
abstract final class ProStudioTheme {
  static const canvas = Color(0xFF090B10);
  static const panel = Color(0xFF12161D);
  static const raised = Color(0xFF1A2029);
  static const border = Color(0xFF29313C);
  static const text = Color(0xFFE8EDF4);
  static const muted = Color(0xFF8994A3);
  static const cyan = Color(0xFF42D9F5);
  static const pink = Color(0xFFFF5EA8);
  static const violet = Color(0xFF9A7BFF);
  static const green = Color(0xFF59D6A4);
  static const exportGradient = LinearGradient(
    colors: [pink, violet, cyan],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  static const mono = TextStyle(
    color: muted,
    fontFamily: 'monospace',
    fontSize: 10,
    letterSpacing: .25,
    fontWeight: FontWeight.w600,
  );

  static BoxDecoration panelDecoration({double radius = 14}) => BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border, width: 1),
      );

  static BoxDecoration raisedDecoration({double radius = 12}) => BoxDecoration(
        color: raised,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border, width: 1),
      );
}
