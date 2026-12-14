import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'cloud/cloud_host_page.dart';
import 'viewer/scan_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [AppColors.deep, AppColors.ink],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight - 42,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _brandRow(),
                      const SizedBox(height: 42),
                      Text(
                        'Two phones.\nOne camera.',
                        style: Theme.of(context).textTheme.displaySmall
                            ?.copyWith(color: Colors.white, fontSize: 42),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Pair a camera phone with a viewing phone over your '
                        'own Wi-Fi. Watch live, save photos, and analyze fish.',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 13.5,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 30),
                      _RoleCard(
                        label: 'HOST',
                        title: 'Share this phone',
                        description: 'Turn this phone into the remote camera.',
                        icon: Icons.videocam_rounded,
                        host: true,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const CloudHostPage(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _RoleCard(
                        label: 'VIEWER',
                        title: 'View another camera',
                        description:
                            'Scan a pairing code and watch the live feed.',
                        icon: Icons.qr_code_scanner_rounded,
                        host: false,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ScanPage(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                      _Steps(),
                      const SizedBox(height: 28),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.lock_outline,
                            size: 13,
                            color: Colors.white54,
                          ),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'No account. No cloud relay. Pairing stays on '
                              'your network.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 10.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _brandRow() {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.cyan, AppColors.teal],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(15),
          ),
          child: const Icon(Icons.water_rounded, color: Colors.white, size: 24),
        ),
        const SizedBox(width: 12),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'AquaCam',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
            Text(
              'REMOTE TANK CAMERA',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            ),
          ],
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white24),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_rounded, size: 12, color: AppColors.mint),
              SizedBox(width: 5),
              Text(
                'LAN',
                style: TextStyle(
                  color: AppColors.mint,
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.label,
    required this.title,
    required this.description,
    required this.icon,
    required this.host,
    required this.onTap,
  });

  final String label;
  final String title;
  final String description;
  final IconData icon;
  final bool host;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = host ? Colors.white : AppColors.ink;
    final secondary = host ? Colors.white70 : AppColors.muted;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: host
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.teal, Color(0xFF0A4E61)],
                  )
                : null,
            color: host ? null : Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: host
                ? Border.all(color: Colors.white.withValues(alpha: 0.12))
                : Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: host
                      ? Colors.white.withValues(alpha: 0.14)
                      : AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(icon, color: foreground, size: 27),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: host ? AppColors.mint : AppColors.teal,
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      title,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: TextStyle(
                        color: secondary,
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: host
                      ? Colors.white.withValues(alpha: 0.14)
                      : AppColors.surface,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    const steps = [
      (Icons.qr_code_2, 'Pair'),
      (Icons.play_circle_outline, 'Watch'),
      (Icons.photo_camera_outlined, 'Capture'),
    ];
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var index = 0; index < steps.length; index++) ...[
          if (index > 0)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Icon(Icons.circle, size: 4, color: Colors.white38),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(steps[index].$1, size: 14, color: Colors.white54),
              const SizedBox(width: 5),
              Text(
                steps[index].$2,
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
