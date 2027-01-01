/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

/// Stands in for an entry of a Spoolman list while it is loaded.
class SpoolListEntryShimmer extends StatelessWidget {
  const SpoolListEntryShimmer({super.key, this.padding = const EdgeInsets.all(8.0)});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);

    Widget box(double width, double height) => DecoratedBox(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
      child: SizedBox(width: width, height: height),
    );

    return Shimmer.fromColors(
      baseColor: Colors.grey,
      highlightColor: themeData.colorScheme.surface,
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            box(18, 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [box(140, 16), const SizedBox(height: 6), box(90, 12)],
              ),
            ),
            const SizedBox(width: 12),
            box(48, 16),
          ],
        ),
      ),
    );
  }
}
