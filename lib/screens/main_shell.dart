import 'package:flutter/material.dart';
import '../services/audio_manager.dart';
import '../services/update_manager.dart';
import '../services/theme_manager.dart';
import '../widgets/sonic_theme_chrome.dart';
import '../widgets/retro_widgets.dart';
import '../widgets/sonic_sheets.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'search_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AudioManager.instance.warmUp();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) UpdateManager.instance.checkForUpdates(context);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      UpdateManager.instance.checkForUpdates(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeManager.instance,
      builder: (context, _) {
        final p = ThemeManager.instance.palette;

        return Scaffold(
          backgroundColor: p.background,
          body: SonicThemeBackdrop(
            background: p.background,
            primaryGlow: p.dynamicSurface,
            secondaryGlow: p.dynamicSecondary,
            isVibrant: p.isVibrant,
            child: Stack(
              children: [
                Column(
                  children: [
                    Expanded(
                      child: IndexedStack(
                        index: _tabIndex,
                        children: [
                          HomeScreen(
                            onOpenSearch: () => setState(() => _tabIndex = 1),
                            onOpenLibrary: () => setState(() => _tabIndex = 2),
                          ),
                          const SearchScreen(),
                          const LibraryScreen(),
                        ],
                      ),
                    ),
                    const MiniPlayerBar(),
                  ],
                ),
                if (p.isRetro) const RetroScanlinesOverlay(opacity: 0.08),
              ],
            ),
          ),
          bottomNavigationBar: SonicThemedNavContainer(
            themeKey: ThemeManager.instance.themeKey,
            p: p,
            child: Container(
            decoration: BoxDecoration(
              color: p.isVibrant
                  ? Color.lerp(p.background, Colors.black, 0.35)
                  : (p.isRetro ? p.surface : p.background),
              border: Border(
                top: BorderSide(
                  color: p.isRetro
                      ? p.border
                      : Colors.white.withValues(alpha: p.isVibrant ? 0.14 : 0.08),
                  width: p.isRetro ? 2.0 : 0.7,
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _NavTabButton(
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home_rounded,
                      label: 'Home',
                      selected: _tabIndex == 0,
                      p: p,
                      onTap: () => setState(() => _tabIndex = 0),
                    ),
                    _NavTabButton(
                      icon: Icons.search_rounded,
                      activeIcon: Icons.search_rounded,
                      label: 'Search',
                      selected: _tabIndex == 1,
                      p: p,
                      onTap: () => setState(() => _tabIndex = 1),
                    ),
                    _NavTabButton(
                      icon: Icons.library_music_outlined,
                      activeIcon: Icons.library_music_rounded,
                      label: 'Library',
                      selected: _tabIndex == 2,
                      p: p,
                      onTap: () => setState(() => _tabIndex = 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ),
        );
      },
    );
  }
}

class _NavTabButton extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final SonicThemePalette p;
  final VoidCallback onTap;

  const _NavTabButton({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                decoration: BoxDecoration(
                  color: selected
                      ? p.accent.withValues(alpha: p.isDark ? 0.14 : 0.22)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
                  border: selected && p.isRetro
                      ? Border.all(color: p.accent, width: 1.5)
                      : null,
                ),
                child: Icon(
                  selected ? activeIcon : icon,
                  size: 22,
                  color: selected ? p.accent : p.textSecondary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: p.label(
                  10.5,
                  color: selected ? p.accent : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
