import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/demo_data.dart';
import '../../services/ui_locale.dart';

/// Material 3's compact breakpoint. Below this the fixed 224px sidebar leaves
/// too little room for page content — measured on a 411dp-wide phone it caused
/// a `RIGHT OVERFLOWED BY 56 PIXELS` warning. The original solves the same
/// problem with a platform sidebar (`PlatformSidebar` / `BottomBarTabItem` in
/// its AOT snapshot); here the compact form is a bottom navigation bar.
bool shellUsesBottomNav(double width) => width < 600;

/// Flat list behind [ShellBottomNav]. Group captions belong to the desktop
/// rail only; the bottom bar keeps the same five pages in the same order.
List<(IconData, String, LcbPage)> get shellNavItems => [
  for (final group in navGroups) ...group.$2,
];

/// Phone-navigation strip. Kept public and free of app state so the platform
/// switch can be tested without pumping the whole Shell (which needs a store
/// and a media kit player).
class ShellBottomNav extends StatelessWidget {
  const ShellBottomNav({super.key, required this.current, required this.onSelect});

  final LcbPage current;
  final ValueChanged<LcbPage> onSelect;

  @override
  Widget build(BuildContext context) {
    final items = shellNavItems;
    final selected = items.indexWhere((item) => item.$3 == current);
    return ValueListenableBuilder<int>(
      valueListenable: UiLocale.revision,
      builder: (context, _, __) => NavigationBar(
        key: const ValueKey('shell-bottom-nav'),
        selectedIndex: selected < 0 ? 0 : selected,
        onDestinationSelected: (index) => onSelect(items[index].$3),
        destinations: [
          for (final (icon, label, _) in items)
            NavigationDestination(icon: Icon(icon), label: UiLocale.tr(label)),
        ],
      ),
    );
  }
}
