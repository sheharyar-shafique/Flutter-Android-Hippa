import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import '../features/auth/auth_controller.dart';

/// App-wide navigation shell — 1:1 port of the web's mobile Sidebar layout
/// (frontend/src/components/layout/Sidebar.tsx):
///
///   • Fixed top bar: Pronote logo left, hamburger right.
///   • Slide-in drawer (280px) with: logo header, nav items with gradient
///     icon tiles + active highlight and emerald dot, trial-countdown pill,
///     user profile chip, Sign out.
///
/// Every authenticated screen wraps its body in AppShell — exactly like every
/// web page wraps in <Sidebar>. Nav items, order, icons, and gradients mirror
/// the web's menuItems list: Dictation / Upload / Notes / Text-to-Note have no
/// entries here because they're reachable from the Capture page, same as web.

// ── Tailwind gradient endpoint colors used by the web sidebar ───────────────
const _rose400 = Color(0xFFFB7185);
const _pink500 = Color(0xFFEC4899);
const _fuchsia400 = Color(0xFFE879F9);
const _cyan400 = Color(0xFF22D3EE);
const _sky500 = Color(0xFF0EA5E9);
const _violet400 = Color(0xFFA78BFA);
const _purple500 = Color(0xFFA855F7);
const _gray500 = Color(0xFF6B7280);
const _amber400 = Color(0xFFFBBF24);
const _orange500 = Color(0xFFF97316);
const _red400 = Color(0xFFF87171);
const _rose500 = Color(0xFFF43F5E);

class _NavItem {
  final String name;
  final IconData icon;
  final String route;
  final List<Color> gradient;
  const _NavItem(this.name, this.icon, this.route, this.gradient);
}

// Mirrors web menuItems (name, icon, href, gradient) exactly.
const List<_NavItem> _kMenuItems = [
  _NavItem('Dashboard', Icons.space_dashboard_outlined, '/dashboard',
      [AppColors.emerald400, AppColors.teal500]),
  _NavItem('Capture', Icons.mic, '/capture', [_rose400, _pink500]),
  _NavItem('Patients', Icons.account_circle_outlined, '/patients',
      [_fuchsia400, _pink500]),
  _NavItem('Templates', Icons.dashboard_customize_outlined, '/templates',
      [_cyan400, _sky500]),
  _NavItem('Analytics', Icons.bar_chart, '/analytics', [_violet400, _purple500]),
  _NavItem('Settings', Icons.settings_outlined, '/settings',
      [AppColors.slate400, _gray500]),
];

const _kTeamItem =
    _NavItem('Team', Icons.groups_outlined, '/team', [_violet400, _purple500]);
const _kEnterpriseItem = _NavItem(
    'Enterprise', Icons.star_outline, '/enterprise', [_amber400, _orange500]);
const _kAdminItem =
    _NavItem('Admin', Icons.people_outline, '/admin', [_red400, _rose500]);

class AppShell extends ConsumerWidget {
  /// Page content rendered below the top bar.
  final Widget body;

  /// Optional floating action button forwarded to the Scaffold.
  final Widget? floatingActionButton;

  const AppShell({super.key, required this.body, this.floatingActionButton});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.bgPrimary,
      appBar: const _TopBar(),
      drawer: const _NavDrawer(),
      floatingActionButton: floatingActionButton,
      body: body,
    );
  }
}

// ── Top bar — web's "Mobile Top Bar" ────────────────────────────────────────
class _TopBar extends StatelessWidget implements PreferredSizeWidget {
  const _TopBar();

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: AppColors.slate900.withValues(alpha: 0.95),
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: const Border(
        bottom: BorderSide(color: Color(0x1AFFFFFF)),
      ),
      titleSpacing: 16,
      title: InkWell(
        onTap: () => context.go('/dashboard'),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.emerald400, AppColors.teal500],
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.auto_awesome, color: Colors.white, size: 15),
            ),
            const SizedBox(width: 10),
            const Text('Pronote',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2)),
          ],
        ),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Builder(
            builder: (context) => Material(
              color: const Color(0x1AFFFFFF),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => Scaffold.of(context).openDrawer(),
                child: const SizedBox(
                  width: 38,
                  height: 38,
                  child: Icon(Icons.menu, color: Colors.white, size: 20),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Drawer — web's SidebarContent ───────────────────────────────────────────
class _NavDrawer extends ConsumerWidget {
  const _NavDrawer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    final currentPath = GoRouterState.of(context).matchedLocation;

    // Same conditional entries as the web's allMenuItems.
    final items = <_NavItem>[
      ..._kMenuItems,
      if (user?.isAdmin ?? false)
        _kAdminItem
      else if (user?.subscriptionPlan == 'group_annual') ...[
        _kTeamItem,
        _kEnterpriseItem,
      ] else if (user?.subscriptionPlan?.startsWith('group') ?? false)
        _kTeamItem,
    ];

    final trialDaysLeft = user?.trialDaysLeft;

    return Drawer(
      width: 280,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppColors.slate900, AppColors.slate900, AppColors.slate800],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Logo header (p-5, border-b white/10)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: Color(0x1AFFFFFF))),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [AppColors.emerald400, AppColors.teal500],
                        ),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.emerald500.withValues(alpha: 0.3),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                      child: const Icon(Icons.auto_awesome,
                          color: Colors.white, size: 18),
                    ),
                    const SizedBox(width: 12),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Pronote',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2)),
                        Text('AI Medical Scribe',
                            style: TextStyle(
                                color: AppColors.emerald400,
                                fontSize: 11,
                                fontWeight: FontWeight.w500)),
                      ],
                    ),
                  ],
                ),
              ),

              // Nav items (p-3, space-y-1)
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final item in items)
                      _NavTile(item: item, currentPath: currentPath),
                  ],
                ),
              ),

              // Trial countdown pill
              if (trialDaysLeft != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: _TrialPill(daysLeft: trialDaysLeft),
                ),

              // Profile + sign out (p-3, border-t white/10)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0x1AFFFFFF))),
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0x0DFFFFFF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  AppColors.emerald400,
                                  AppColors.teal500
                                ],
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Text(user?.initial ?? 'D',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(user?.name ?? 'Doctor',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500)),
                                Text(user?.specialty ?? 'Clinician',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: AppColors.slate400,
                                        fontSize: 11)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          await ref
                              .read(authControllerProvider.notifier)
                              .logout();
                          if (context.mounted) context.go('/');
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          child: Row(
                            children: const [
                              Icon(Icons.logout,
                                  color: AppColors.slate400, size: 18),
                              SizedBox(width: 12),
                              Text('Sign out',
                                  style: TextStyle(
                                      color: AppColors.slate400,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500)),
                            ],
                          ),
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
  }
}

class _NavTile extends StatelessWidget {
  final _NavItem item;
  final String currentPath;
  const _NavTile({required this.item, required this.currentPath});

  bool get _isActive =>
      currentPath == item.route || currentPath.startsWith('${item.route}/');

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: _isActive ? const Color(0x26FFFFFF) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            Navigator.pop(context);
            if (currentPath != item.route) context.go(item.route);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    gradient: _isActive
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: item.gradient,
                          )
                        : null,
                    color: _isActive ? null : const Color(0x0DFFFFFF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(item.icon,
                      size: 16,
                      color: _isActive ? Colors.white : AppColors.slate400),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(item.name,
                      style: TextStyle(
                          color: _isActive ? Colors.white : AppColors.slate400,
                          fontSize: 14,
                          fontWeight: FontWeight.w500)),
                ),
                if (_isActive)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: AppColors.emerald400,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrialPill extends StatelessWidget {
  final int daysLeft;
  const _TrialPill({required this.daysLeft});

  @override
  Widget build(BuildContext context) {
    final Color border, dot, text;
    if (daysLeft <= 3) {
      border = _red400.withValues(alpha: 0.5);
      dot = _red400;
      text = const Color(0xFFFCA5A5); // red-300
    } else if (daysLeft <= 7) {
      border = _amber400.withValues(alpha: 0.5);
      dot = _amber400;
      text = const Color(0xFFFCD34D); // amber-300
    } else {
      border = const Color(0x33FFFFFF);
      dot = AppColors.slate400;
      text = AppColors.slate300;
    }
    final bg = daysLeft <= 3
        ? _red400.withValues(alpha: 0.1)
        : daysLeft <= 7
            ? _amber400.withValues(alpha: 0.1)
            : const Color(0x0DFFFFFF);

    final label = daysLeft == 0
        ? 'Trial expires today!'
        : 'Your trial expires in $daysLeft day${daysLeft == 1 ? '' : 's'}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(50),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: text, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
