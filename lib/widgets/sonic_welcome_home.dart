import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/audio_manager.dart';
import '../services/sonic_dj_engine.dart';
import '../services/theme_manager.dart';
import '../services/update_manager.dart';

class SonicWelcomeManager {
  static const String _welcomeDoneKey = 'sonic_v31_welcome_done';
  static bool _checkedThisRun = false;

  static Future<void> showIfFirstLaunch(BuildContext context) async {
    if (_checkedThisRun) return;
    _checkedThisRun = true;
    await SonicDjEngine.instance.init();

    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool(_welcomeDoneKey) ?? false;
    if (!done && context.mounted) {
      await openTasteSetup(context);
    }
  }

  static Future<void> openTasteSetup(BuildContext context) async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => const SonicFirstLaunchScreen(),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
          child: child,
        ),
      ),
    );
  }

  static Future<void> markComplete() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_welcomeDoneKey, true);
  }
}

class SonicFirstLaunchScreen extends StatefulWidget {
  const SonicFirstLaunchScreen({super.key});

  @override
  State<SonicFirstLaunchScreen> createState() => _SonicFirstLaunchScreenState();
}

class _SonicFirstLaunchScreenState extends State<SonicFirstLaunchScreen> {
  static const List<({String key, String title, String tag, Color color, IconData icon})>
      _decks = [
    (
      key: 'gaming',
      title: 'Cyber Gaming',
      tag: 'RGB HUD Cockpit',
      color: Color(0xFF00FF88),
      icon: Icons.sports_esports_rounded,
    ),
    (
      key: 'sunset',
      title: 'Sunset Lo-Fi',
      tag: 'Spinning Vinyl Deck',
      color: Color(0xFFFFB74D),
      icon: Icons.album_rounded,
    ),
    (
      key: 'oled',
      title: 'Midnight OLED',
      tag: 'Pure Black AMOLED',
      color: Color(0xFF38BDF8),
      icon: Icons.contrast_rounded,
    ),
    (
      key: 'vibrant',
      title: 'Dynamic Vibrant',
      tag: 'Aurora Glass Stage',
      color: Color(0xFFE040FB),
      icon: Icons.auto_awesome_rounded,
    ),
    (
      key: 'retro',
      title: 'Retro Hi-Fi',
      tag: 'CRT Cassette Deck',
      color: Color(0xFFFF9800),
      icon: Icons.radio_rounded,
    ),
    (
      key: 'dark',
      title: 'Midnight Dark',
      tag: 'Studio Monitor',
      color: Color(0xFF1DB954),
      icon: Icons.graphic_eq_rounded,
    ),
  ];

  static const List<String> _tasteOptions = [
    'Tamil',
    'Hindi',
    'English',
    'Telugu',
    'Malayalam',
    'Kannada',
    'Gaming & Phonk',
    'Lo-Fi Chill',
    'Hip-Hop & Rap',
    'Melodic Pop',
    'Indie & Rock',
    'Korean / Anime',
  ];

  final Set<String> _selectedTags = {};

  @override
  void initState() {
    super.initState();
    _selectedTags.addAll(SonicDjEngine.instance.tasteTags);
    if (_selectedTags.isEmpty) {
      _selectedTags.addAll(['Tamil', 'English']);
    }
  }

  Future<void> _finish({required bool startDj}) async {
    HapticFeedback.mediumImpact();
    await SonicDjEngine.instance.setTasteTags(_selectedTags.toList());
    await SonicWelcomeManager.markComplete();
    if (!mounted) return;
    Navigator.of(context).pop();
    if (startDj) {
      AudioManager.instance.startPersonalizedDj(moodId: 'personal');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeManager.instance,
      builder: (context, _) {
        final tm = ThemeManager.instance;
        final p = tm.palette;
        final activeKey = tm.themeKey;

        return Scaffold(
          backgroundColor: p.background,
          body: Container(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.0, -0.75),
                radius: 1.2,
                colors: [
                  p.accent.withValues(alpha: 0.20),
                  p.background,
                ],
              ),
            ),
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: p.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(
                                    p.isRetro ? 0 : 999,
                                  ),
                                  border: Border.all(
                                    color: p.accent.withValues(alpha: 0.55),
                                  ),
                                ),
                                child: Text(
                                  'SONIC 3.1 • WELCOME',
                                  style: p.label(10, color: p.accent),
                                ),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: () => _finish(startDj: false),
                                child: Text(
                                  'Skip',
                                  style: p.label(12, color: p.textSecondary),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Your Sound.\nYour Deck.',
                            style: p.heading(32, color: p.textPrimary),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Pick how Sonic looks and tell your Personal DJ what languages & vibes you love.',
                            style: p.body(
                              14,
                              color: p.textSecondary,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 26),

                          // Step 1: Visual Deck Picker
                          Text(
                            '1. CHOOSE YOUR VISUAL DECK',
                            style: p.label(11, color: p.accent),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 116,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _decks.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (_, i) {
                                final d = _decks[i];
                                final selected = activeKey == d.key;
                                return GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    tm.setThemeByKey(d.key);
                                  },
                                  child: AnimatedContainer(
                                    duration:
                                        const Duration(milliseconds: 200),
                                    width: 146,
                                    padding: const EdgeInsets.all(13),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? d.color.withValues(alpha: 0.18)
                                          : p.surface,
                                      borderRadius: BorderRadius.circular(
                                        d.key == 'retro' || d.key == 'gaming'
                                            ? 4
                                            : 18,
                                      ),
                                      border: Border.all(
                                        color: selected
                                            ? d.color
                                            : Colors.white
                                                .withValues(alpha: 0.12),
                                        width: selected ? 2 : 1,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(d.icon,
                                                color: d.color, size: 22),
                                            const Spacer(),
                                            if (selected)
                                              Icon(
                                                Icons.check_circle_rounded,
                                                color: d.color,
                                                size: 18,
                                              ),
                                          ],
                                        ),
                                        const Spacer(),
                                        Text(
                                          d.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: p.body(
                                            13.5,
                                            color: p.textPrimary,
                                            weight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          d.tag,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: p.body(
                                            11,
                                            color: selected
                                                ? d.color
                                                : p.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 26),

                          // Step 2: Languages & Vibes for Personal DJ
                          Text(
                            '2. PICK YOUR LANGUAGES & VIBES',
                            style: p.label(11, color: p.accent),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Mix as many languages as you like—imports & DJ respect each song.',
                            style: p.body(12.5, color: p.textSecondary),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _tasteOptions.map((tag) {
                              final picked = _selectedTags.contains(tag);
                              return GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    if (picked && _selectedTags.length > 1) {
                                      _selectedTags.remove(tag);
                                    } else {
                                      _selectedTags.add(tag);
                                    }
                                  });
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: picked ? p.accent : p.surface,
                                    borderRadius: BorderRadius.circular(
                                      p.isRetro || activeKey == 'gaming'
                                          ? 4
                                          : 999,
                                    ),
                                    border: Border.all(
                                      color: picked
                                          ? p.accent
                                          : Colors.white
                                              .withValues(alpha: 0.14),
                                    ),
                                  ),
                                  child: Text(
                                    tag,
                                    style: p.label(
                                      11.5,
                                      color: picked
                                          ? Colors.black
                                          : p.textPrimary,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Bottom Launch Controls
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
                    child: Column(
                      children: [
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: p.accent,
                              foregroundColor: Colors.black,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  p.isRetro || activeKey == 'gaming' ? 6 : 16,
                                ),
                              ),
                            ),
                            onPressed: () => _finish(startDj: true),
                            icon: const Icon(Icons.auto_awesome_rounded),
                            label: Text(
                              'Launch My Personal DJ Mix',
                              style: p.label(13, color: Colors.black),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 44,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.18),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  p.isRetro || activeKey == 'gaming' ? 6 : 14,
                                ),
                              ),
                            ),
                            onPressed: () => _finish(startDj: false),
                            child: Text(
                              'Go to Home',
                              style: p.label(12, color: p.textPrimary),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Redesigned Theme-Adaptive Home Hero Deck shown at the top of HomeScreen
class SonicHomeHeroDeck extends StatelessWidget {
  const SonicHomeHeroDeck({super.key});

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good Morning';
    if (h < 17) return 'Good Afternoon';
    if (h < 21) return 'Good Evening';
    return 'Late Night Session';
  }

  String _deckBadge(String key) {
    switch (key) {
      case 'gaming':
        return 'GAMING HUD // ONLINE';
      case 'sunset':
        return '33 RPM LOUNGE';
      case 'oled':
        return 'AMOLED PURE';
      case 'retro':
        return 'HI-FI STEREO DECK';
      case 'vibrant':
        return 'AURORA STAGE';
      default:
        return 'SONIC STUDIO';
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        ThemeManager.instance,
        AudioManager.instance,
        SonicDjEngine.instance,
      ]),
      builder: (context, _) {
        final tm = ThemeManager.instance;
        final audio = AudioManager.instance;
        final dj = SonicDjEngine.instance;
        final p = tm.palette;
        final key = tm.themeKey;
        final isSharp = p.isRetro || key == 'gaming';

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Theme-Unique Hero Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: key == 'oled' ? Colors.black : p.surface,
                  gradient: key == 'oled' || p.isRetro
                      ? null
                      : LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            p.accent.withValues(alpha: 0.18),
                            p.surface,
                            p.accentSecondary.withValues(alpha: 0.14),
                          ],
                        ),
                  borderRadius: BorderRadius.circular(isSharp ? 4 : 22),
                  border: Border.all(
                    color: key == 'gaming' || p.isRetro
                        ? p.accent.withValues(alpha: 0.7)
                        : Colors.white.withValues(alpha: 0.12),
                    width: key == 'gaming' || p.isRetro ? 1.5 : 1.0,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: p.accent.withValues(alpha: 0.18),
                            borderRadius:
                                BorderRadius.circular(isSharp ? 2 : 999),
                          ),
                          child: Text(
                            _deckBadge(key),
                            style: p.label(9.5, color: p.accent),
                          ),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: () =>
                              SonicWelcomeManager.openTasteSetup(context),
                          child: Row(
                            children: [
                              Icon(Icons.tune_rounded,
                                  size: 15, color: p.textSecondary),
                              const SizedBox(width: 4),
                              Text(
                                'Tune',
                                style: p.label(10.5, color: p.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        GestureDetector(
                          onTap: () => UpdateManager.instance.checkForUpdates(
                            context,
                            manual: true,
                          ),
                          child: Icon(
                            Icons.system_update_rounded,
                            size: 18,
                            color: p.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(_greeting(), style: p.heading(22)),
                    const SizedBox(height: 3),
                    Text(
                      dj.currentReason,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: p.body(12.5, color: p.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: audio.isLoadingDj
                                ? null
                                : () {
                                    HapticFeedback.mediumImpact();
                                    audio.startPersonalizedDj(
                                      moodId: 'personal',
                                    );
                                  },
                            child: Container(
                              height: 44,
                              decoration: BoxDecoration(
                                color: p.accent,
                                borderRadius: BorderRadius.circular(
                                  isSharp ? 4 : 14,
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (audio.isLoadingDj)
                                    const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.black,
                                      ),
                                    )
                                  else
                                    const Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 18,
                                      color: Colors.black,
                                    ),
                                  const SizedBox(width: 7),
                                  Text(
                                    audio.isDjMode
                                        ? 'Refresh Personal DJ'
                                        : 'Play Personal DJ',
                                    style: p.label(12, color: Colors.black),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 1-Tap Mood Switcher Strip
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: SonicDjEngine.moods.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final mood = SonicDjEngine.moods[i];
                    final active =
                        audio.isDjMode && dj.activeMoodId == mood.id;
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        audio.startPersonalizedDj(moodId: mood.id);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: active ? p.accent : p.card,
                          borderRadius:
                              BorderRadius.circular(isSharp ? 4 : 999),
                          border: Border.all(
                            color: active
                                ? p.accent
                                : Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        child: Text(
                          mood.title,
                          style: p.label(
                            11,
                            color: active ? Colors.black : p.textPrimary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
