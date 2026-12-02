import 'package:flutter/material.dart';

import '../../theme/colors.dart';

/// Shared responsive two-pane layout for detail pages (album, artist, playlist).
/// Uses a side-by-side layout on wide screens and a single scrolling column on compact screens.
class MasterDetailLayout extends StatelessWidget {
  final Widget header;
  final List<Widget> items;
  final double breakpoint;

  const MasterDetailLayout({
    super.key,
    required this.header,
    required this.items,
    this.breakpoint = 760,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= breakpoint) {
          final headerWidth =
              (constraints.maxWidth * 0.34).clamp(280.0, 380.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: headerWidth,
                child: SingleChildScrollView(
                  child: header,
                ),
              ),
              VerticalDivider(width: 1, color: colors.divider),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, index) => items[index],
                ),
              ),
            ],
          );
        }

        return ListView(
          children: [
            header,
            ...ListTile.divideTiles(
              context: context,
              tiles: items,
            ),
          ],
        );
      },
    );
  }
}
