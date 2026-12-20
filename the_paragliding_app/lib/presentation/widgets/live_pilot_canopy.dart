import 'package:flutter/material.dart';

/// The canopy box size beside a two-line map label.
const double livePilotCanopyMapSize = 42;

/// The canopy box size in a pilot row of the side panel.
const double livePilotCanopyPanelSize = 28;

/// The hand-drawn canopy mark for one live pilot.
///
/// The canopy carries the status colour. The white keyline and the ink
/// outline match the landing windsock. The pilot and the suspension lines
/// stay white and ink so the mark still reads on light map terrain.
class LivePilotCanopy extends StatelessWidget {
  const LivePilotCanopy({
    super.key,
    required this.color,
    required this.size,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _CanopyPainter(color: color)),
    );
  }
}

class _CanopyPainter extends CustomPainter {
  const _CanopyPainter({required this.color});

  final Color color;

  static const Color _ink = Color(0xFF0E1720);

  static final Path _canopy = Path()
    ..moveTo(4, 28)
    ..quadraticBezierTo(32, -10, 60, 28)
    ..quadraticBezierTo(32, 22, 4, 28)
    ..close();

  static final Path _suspension = Path()
    ..moveTo(20, 26)
    ..lineTo(32, 42)
    ..moveTo(32, 25)
    ..lineTo(32, 42)
    ..moveTo(44, 26)
    ..lineTo(32, 42);

  static final Path _cells = Path()
    ..moveTo(22, 11.5)
    ..cubicTo(21, 16, 20.5, 20, 20, 25)
    ..moveTo(32, 9)
    ..lineTo(32, 25)
    ..moveTo(42, 11.5)
    ..cubicTo(43, 16, 43.5, 20, 44, 25);

  static final Path _pilotBody = Path()
    ..moveTo(28.6, 48.5)
    ..lineTo(35.4, 48.5)
    ..lineTo(33.8, 53)
    ..lineTo(30.2, 53)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 64;
    canvas.save();
    canvas.scale(scale);

    final lineHalo = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final lineInk = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(_suspension, lineHalo);
    canvas.drawPath(_suspension, lineInk);

    final canopyHalo = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final canopyFill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final canopyInk = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(_canopy, canopyHalo);
    canvas.drawPath(_canopy, canopyFill);
    canvas.drawPath(_canopy, canopyInk);

    final cellInk = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_cells, cellInk);

    final pilotFill = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final pilotInk = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;

    canvas.drawCircle(const Offset(32, 45), 3.4, pilotFill);
    canvas.drawCircle(const Offset(32, 45), 3.4, pilotInk);
    canvas.drawPath(_pilotBody, pilotFill);
    canvas.drawPath(_pilotBody, pilotInk);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CanopyPainter oldDelegate) =>
      oldDelegate.color != color;
}
