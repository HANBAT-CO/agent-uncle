import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

const paper = Color(0xFFF5F4EF);
const ink = Color(0xFF1C1C1C);
const muted = Color(0xFF6E6E6E);
const green = Color(0xFF17584C);
const failureRed = Color(0xFFA32F38);

TextStyle type(
  double size, {
  Color color = ink,
  bool bold = false,
  double height = 1.4,
}) => TextStyle(
  fontFamily: 'Paperlogy',
  fontSize: size,
  height: height,
  letterSpacing: 0,
  color: color,
  fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
  leadingDistribution: TextLeadingDistribution.even,
);

Widget artwork(String name, [double size = 24]) => SvgPicture.asset(
  'assets/icons/$name.svg',
  width: size,
  height: size,
  excludeFromSemantics: true,
);

class SummaryButton extends StatelessWidget {
  const SummaryButton(
    this.label, {
    required this.onTap,
    this.fill = false,
    this.outline = false,
    this.icon,
    super.key,
  });
  final String label;
  final VoidCallback? onTap;
  final bool fill;
  final bool outline;
  final Widget? icon;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: TextButton(
      style: TextButton.styleFrom(
        backgroundColor: fill
            ? (onTap == null ? const Color(0xFFD3E0DE) : green)
            : (outline ? const Color(0xFFEEF4F3) : Colors.transparent),
        side: outline ? const BorderSide(color: green) : null,
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: onTap,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[icon!, const SizedBox(width: 8)],
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: type(16, bold: true, color: fill ? Colors.white : green),
            ),
          ),
        ],
      ),
    ),
  );
}
