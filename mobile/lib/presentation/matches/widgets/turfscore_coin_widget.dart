import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/theme.dart';

class TurfScoreCoinWidget extends StatelessWidget {
  final String side;
  final double size;
  final double rotationY;

  const TurfScoreCoinWidget({
    super.key,
    required this.side,
    this.size = 112,
    this.rotationY = 0,
  });

  @override
  Widget build(BuildContext context) {
    final front = math.cos(rotationY) >= 0;
    final heads = front == (side == 'HEADS');
    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.diagonal3Values(math.cos(rotationY).abs(), 1, 1),
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.08),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: heads ? AppColors.primaryDark : AppColors.primaryTint,
          border: Border.all(color: AppColors.primary, width: 2),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
                color: heads ? AppColors.heroLabel : AppColors.outline),
          ),
          child: Center(
            child: Icon(
              heads ? Icons.shield_outlined : Icons.sports_cricket_outlined,
              size: size * 0.36,
              color: heads ? AppColors.surface : AppColors.primaryDark,
            ),
          ),
        ),
      ),
    );
  }
}
