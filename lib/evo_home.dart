import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'main.dart';
import 'pos/simple_pos_module_screen.dart';
import 'screens/pay_by_link_screen.dart';
import 'screens/pay_screen.dart';
import 'screens/settlement_screen.dart';

class EvoHome extends StatefulWidget {
  final String token;
  final String? email;
  const EvoHome({Key? key, required this.token, this.email}) : super(key: key);

  @override
  State<EvoHome> createState() => _EvoHomeState();
}

class _EvoHomeState extends State<EvoHome> {
  bool _showMenu = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GradientBackground(
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image(
                    image: const ResizeImage(
                      kLogoAsset,
                      height: kLogoCacheHeight,
                    ),
                    height: 120,
                    gaplessPlayback: true,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 12),
                  // const Text(
                  //   'Just Order Online',
                  //   style: TextStyle(
                  //     fontSize: 18,
                  //     fontWeight: FontWeight.w500,
                  //     color: AppColors.textMuted,
                  //     letterSpacing: 4,
                  //   ),
                  // ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.topLeft,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.surfaceCard.withOpacity(0.6),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.borderPurple),
                    ),
                    child: IconButton(
                      icon: const Icon(
                        Icons.menu,
                        size: 28,
                        color: AppColors.textPrimary,
                      ),
                      onPressed: () => setState(() => _showMenu = true),
                    ),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: SizedBox(height: 72, child: _LogosTicker()),
              ),
            ),
            if (_showMenu)
              _MenuOverlay(
                onClose: () => setState(() => _showMenu = false),
                token: widget.token,
                email: widget.email,
              ),
          ],
        ),
      ),
    );
  }
}

class _MenuOverlay extends StatelessWidget {
  final VoidCallback onClose;
  final String token;
  final String? email;
  const _MenuOverlay({required this.onClose, required this.token, this.email});

  @override
  Widget build(BuildContext context) {
    final items = [
      _MenuItem('Open POS', Icons.storefront_rounded, () {
        onClose();
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SimplePosModuleScreen()),
        );
      }),
      _MenuItem('Sale', Icons.point_of_sale, () {
        onClose();
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => PayScreen(token: token)));
      }),
      _MenuItem('Pay By Link', Icons.link_rounded, () {
        onClose();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PayByLinkScreen(token: token),
          ),
        );
      }),
      _MenuItem('Transaction', Icons.account_balance, () {
        onClose();
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const SettlementScreen()));
      }),
      _MenuItem('Receipt', Icons.receipt_long, () {
        onClose();
        _showInfo(context, 'Receipt not yet implemented');
      }),
      _MenuItem('Report', Icons.bar_chart, () {
        onClose();
        _showInfo(context, 'Report not yet implemented'); 
      }),
      _MenuItem('Close Application', Icons.close, () async {
        onClose();
        await Future.delayed(const Duration(milliseconds: 100));
        SystemNavigator.pop(); 
      }),
    ];

    return GestureDetector(
      onTap: onClose,
      child: Container(
        color: Colors.black.withOpacity(0.6),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Container(
                decoration: BoxDecoration(
                  gradient: AppGradients.cardSurfaceGradient,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: AppColors.borderPurple, width: 1.2),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryPurple.withOpacity(0.25),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                    BoxShadow(
                      color: Colors.black.withOpacity(0.5),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: AppColors.borderPurple,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      GradientText(
                        'Transactions',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (email != null && email!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          email!,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      ...items.map((m) => _MenuButton(item: m)).toList(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showInfo(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}

class _MenuItem {
  final String title;
  final IconData icon;
  final VoidCallback onTap;
  _MenuItem(this.title, this.icon, this.onTap);
}

class _MenuButton extends StatelessWidget {
  final _MenuItem item;
  const _MenuButton({required this.item});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InkWell(
        onTap: item.onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            gradient: AppGradients.menuButtonGradient,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: AppColors.primaryPurpleDark.withOpacity(0.4),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primaryPurple.withOpacity(0.2),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              const SizedBox(width: 16),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppColors.accentPink.withOpacity(0.25),
                      AppColors.primaryPurple.withOpacity(0.25),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(item.icon, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  item.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppColors.surfaceCardAlt.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.chevron_right,
                  color: AppColors.textMuted,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
            ],
          ),
        ),
      ),
    );
  }
}

class _LogosTicker extends StatefulWidget {
  @override
  State<_LogosTicker> createState() => _LogosTickerState();
}

class _LogosTickerState extends State<_LogosTicker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final ScrollController _scroll;
  final List<MapEntry<String, List<Color>>> _brands = const [
    MapEntry('VISA', [Color(0xFF1A1F71), Color(0xFF4B59D5)]),
    MapEntry('Mastercard', [Color(0xFFEB001B), Color(0xFFFF5F00)]),
    MapEntry('AMEX', [Color(0xFF006FCF), Color(0xFF4C7CBA)]),
    MapEntry('RuPay', [Color(0xFF6A1B9A), Color(0xFF9C27B0)]),
    MapEntry('JCB', [Color(0xFF00A651), Color(0xFF4CAF50)]),
    MapEntry('UnionPay', [Color(0xFFE53935), Color(0xFFFF7043)]),
  ];
  static const int _repeatFactor = 20;

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController();
    _anim =
        AnimationController(vsync: this, duration: const Duration(seconds: 30))
          ..addListener(_tick)
          ..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(
      const ResizeImage(kLogoAsset, height: kLogoCacheHeight),
      context,
    );
  }

  void _tick() {
    if (!_scroll.hasClients) return;
    final next = _scroll.offset + 1.0;
    final max = _scroll.position.maxScrollExtent;
    if (next >= max) {
      _scroll.jumpTo(0);
    } else {
      _scroll.jumpTo(next);
    }
  }

  @override
  void dispose() {
    _anim.removeListener(_tick);
    _anim.dispose(); 
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      controller: _scroll,
      physics: const NeverScrollableScrollPhysics(),
      scrollDirection: Axis.horizontal,
      itemExtent: 110,
      itemCount: _brands.length * _repeatFactor,
      itemBuilder: (_, i) {
        final b = _brands[i % _brands.length];
        return Center(child: _logo(b.key, b.value));
      },
    );
  }

  Widget _logo(String text, List<Color> colors) {
    return Container(
      height: 40,
      constraints: const BoxConstraints(minWidth: 84),
      alignment: Alignment.center,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            colors.first.withOpacity(0.15),
            colors.last.withOpacity(0.15),
          ],
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.first.withOpacity(0.35), width: 1),
      ),
      child: ShaderMask(
        shaderCallback: (bounds) =>
            LinearGradient(colors: colors).createShader(bounds),
        child: Text(
          text,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13,
            height: 1.1,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
