
import 'package:flutter/material.dart';

import 'mobile_motion.dart';
import 'mobile_theme.dart';

/// Phone top bar: menu (opens the threads drawer), title, save (once there
/// is a draft), Ask Octo and the OctoCredits balance.
class GhostWriterMobileTopBar extends StatelessWidget {
  const GhostWriterMobileTopBar({
    super.key,
    required this.credits,
    required this.saving,
    this.onSave,
    this.onAskOcto,
  });

  final int credits;
  final bool saving;

  /// Null hides the save button (nothing to save on the landing screen).
  final VoidCallback? onSave;

  /// Opens Ask Octo. Null hides its button.
  final VoidCallback? onAskOcto;

  @override
  Widget build(BuildContext context) {
    final onSave = this.onSave;

    const radius = BorderRadius.all(Radius.circular(27));

    // A flat bar on the page colour.
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: DecoratedBox(
        decoration: const BoxDecoration(borderRadius: radius),
        child: ClipRRect(
          borderRadius: radius,
          child: SizedBox(
            child: Container(
              height: 54,
              padding: const EdgeInsets.only(left: 5, right: 9),
              child: Row(
                children: [
                  GwPressable(
                    tooltip: 'Essays',
                    onTap: () => Scaffold.of(context).openDrawer(),
                    child: Container(
                      width: kGwButton,
                      height: kGwButton,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0x14FFFFFF),
                      ),
                      child: const Center(child: _MenuGlyph()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Image.asset(GwAssets.ghost, width: 28, height: 28),
                  const SizedBox(width: 7),
                  const Expanded(child: GwWordmark(fontSize: 15)),
                  if (onSave != null)
                    GwPressable(
                      tooltip: saving ? 'Saving...' : 'Save',
                      onTap: saving ? null : onSave,
                      child: SizedBox(
                        width: kGwButton,
                        height: kGwButton,
                        child: Icon(
                          saving
                              ? Icons.hourglass_top_rounded
                              : Icons.save_outlined,
                          color: Colors.white70,
                          size: 21,
                        ),
                      ),
                    ),
                  if (onAskOcto != null) ...[
                    GwPressable(
                      tooltip: 'Ask Octo',
                      onTap: onAskOcto,
                      child: SizedBox(
                        width: 40,
                        height: kGwButton,
                        child: Center(
                          child: Image.asset(
                            GwAssets.octo,
                            width: 28,
                            height: 28,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  OctoCreditsPill(credits: credits),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The module's name, "Essays", in plain text.
class GwWordmark extends StatelessWidget {
  const GwWordmark({super.key, required this.fontSize});

  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Text(
      'Essays',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white,
        fontSize: fontSize + 1,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

/// Two uneven bars, in the style of the ChatGPT menu icon.
class _MenuGlyph extends StatelessWidget {
  const _MenuGlyph();

  @override
  Widget build(BuildContext context) {
    Widget bar(double width) => Container(
      width: width,
      height: 2,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(2),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [bar(18), const SizedBox(height: 5), bar(11)],
    );
  }
}

/// OctoCredits balance: a flat coin and the number, in a hairline pill.
class OctoCreditsPill extends StatefulWidget {
  const OctoCreditsPill({super.key, required this.credits, this.onTap});

  final int credits;
  final VoidCallback? onTap;

  @override
  State<OctoCreditsPill> createState() => _OctoCreditsPillState();
}

class _OctoCreditsPillState extends State<OctoCreditsPill> {

  static String _format(int value) {
    final digits = value.toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(999));

    return Semantics(
      label: '${widget.credits} OctoCredits',
      child: GwPressable(
        tooltip: 'OctoCredits',
        haptic: GwHaptic.selection,
        pressedScale: 0.93,
        onTap: widget.onTap ?? () {},
        child: Container(
          height: 34,
          padding: const EdgeInsets.all(1),
          decoration: const BoxDecoration(
            borderRadius: radius,
            color: GwColors.border,
          ),
          child: Container(
            decoration: const BoxDecoration(
              borderRadius: radius,
              color: GwColors.bar,
            ),
            padding: const EdgeInsets.only(left: 5, right: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _Coin(),
                const SizedBox(width: 7),
                ExcludeSemantics(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: widget.credits.toDouble()),
                    duration: const Duration(milliseconds: 1100),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, _) => Text(
                      _format(value.round()),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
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

class _Coin extends StatelessWidget {
  const _Coin();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: GwColors.gold,
      ),
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF5A3A00), width: 2.2),
        ),
      ),
    );
  }
}
