import 'dart:math' as math;
import 'package:flutter/material.dart';

class PersonalBondAmbientBackground extends StatefulWidget {
  const PersonalBondAmbientBackground({super.key});

  @override
  State<PersonalBondAmbientBackground> createState() =>
      _PersonalBondAmbientBackgroundState();
}

class _PersonalBondAmbientBackgroundState
    extends State<PersonalBondAmbientBackground> with TickerProviderStateMixin {
  late final AnimationController _breath;
  late final AnimationController _particles;

  @override
  void initState() {
    super.initState();
    _breath =
        AnimationController(vsync: this, duration: const Duration(seconds: 5))
          ..repeat(reverse: true);
    _particles =
        AnimationController(vsync: this, duration: const Duration(seconds: 18))
          ..repeat();
  }

  @override
  void dispose() {
    _breath.dispose();
    _particles.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: Listenable.merge([_breath, _particles]),
        builder: (context, _) => Stack(children: [
          const DecoratedBox(decoration: BoxDecoration(color: Colors.black)),
          Positioned(
              top: -120,
              left: -110,
              child: _Glow(
                  color: const Color(0xFFFF4DA6).withValues(alpha: .18),
                  size: 310)),
          Positioned(
              bottom: -130,
              right: -120,
              child: _Glow(
                  color: const Color(0xFF00D4FF).withValues(alpha: .17),
                  size: 340)),
          Center(
            child: Transform.scale(
              scale: .92 + _breath.value * .08,
              child: Opacity(
                opacity: .11 + _breath.value * .045,
                child: ShaderMask(
                  shaderCallback: (rect) => const RadialGradient(
                    colors: [Colors.white, Colors.white70, Colors.transparent],
                    stops: [0, .58, 1],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: Image.asset('assets/icon/app_icon.png',
                      width: 270, height: 270, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
          Positioned.fill(
              child: CustomPaint(painter: _EmberPainter(_particles.value))),
        ]),
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  final Color color;
  final double size;
  const _Glow({required this.color, required this.size});
  @override
  Widget build(BuildContext context) => IgnorePointer(
      child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
            BoxShadow(color: color, blurRadius: 95, spreadRadius: 24)
          ])));
}

class _EmberPainter extends CustomPainter {
  final double progress;
  const _EmberPainter(this.progress);
  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(92329);
    for (var i = 0; i < 82; i++) {
      final x = random.nextDouble() * size.width;
      final baseY = random.nextDouble() * size.height;
      final y =
          (baseY - progress * size.height * (.35 + random.nextDouble() * .7)) %
              size.height;
      final radius = .7 + random.nextDouble() * 2.4;
      final color = [
        const Color(0xFFFF4DA6),
        const Color(0xFF00D4FF),
        const Color(0xFFA855F7)
      ][i % 3];
      final isBright = i % 5 == 0;
      final paint = Paint()
        ..color = color.withValues(
          alpha: isBright
              ? .42 + random.nextDouble() * .38
              : .10 + random.nextDouble() * .28,
        );
      if (isBright) {
        paint.maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2);
      }
      canvas.drawCircle(
        Offset(x, y),
        isBright ? radius * 1.35 : radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EmberPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
