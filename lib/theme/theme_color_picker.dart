import 'package:material_ui/material_ui.dart';

import 'palette.dart';

const _themeSwatches = <Color>[
  Color(0xFFE85D4A),
  Color(0xFFF08A3C),
  Color(0xFFE6A817),
  Color(0xFFD4B106),
  Color(0xFF8FA31E),
  Color(0xFF5B8E3A),
  Color(0xFF1F9D76),
  Color(0xFF0F9B8E),
  Color(0xFF0C8EA8),
  Color(0xFF2386D6),
  Color(0xFF3761D9),
  Color(0xFF5B5BD6),
  Color(0xFF8E4EC6),
  Color(0xFFC247A3),
  Color(0xFFD95C8A),
  Color(0xFFB85C44),
  Color(0xFF8D6E63),
  Color(0xFF607D8B),
];

Future<Color?> showThemeColorPicker(
  BuildContext context, {
  required Color initial,
}) => showModalBottomSheet<Color>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _ThemeColorPicker(initial: initial),
);

class _ThemeColorPicker extends StatefulWidget {
  const _ThemeColorPicker({required this.initial});

  final Color initial;

  @override
  State<_ThemeColorPicker> createState() => _ThemeColorPickerState();
}

class _ThemeColorPickerState extends State<_ThemeColorPicker> {
  late HSVColor _hsv;

  Color get _color => _hsv.toColor();

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initial.withAlpha(0xFF));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = _color;
    final rgb = accent.toARGB32() & 0xFFFFFF;
    final hex = '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('自定义主题色', style: theme.textTheme.titleLarge),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    hex,
                    key: const ValueKey('theme-color-hex'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '拖动调色盘选择颜色，浅色与深色外观会自动适配',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _ThemePreview(
                    label: '浅色',
                    colors: PaletteColors.fromAccent(
                      accent,
                      Brightness.light,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ThemePreview(
                    label: '深色',
                    colors: PaletteColors.fromAccent(accent, Brightness.dark),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            AspectRatio(
              aspectRatio: 1.8,
              child: _SaturationValuePad(
                hsv: _hsv,
                onChanged: (next) => setState(() => _hsv = next),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 28,
              child: _HueBar(
                hue: _hsv.hue,
                onChanged: (hue) =>
                    setState(() => _hsv = _hsv.withHue(hue)),
              ),
            ),
            const SizedBox(height: 14),
            Text('精选色盘', style: theme.textTheme.titleSmall),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var i = 0; i < _themeSwatches.length; i++)
                  _swatch(i, _themeSwatches[i], rgb),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 50),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('theme-color-apply'),
                    onPressed: () => Navigator.pop(context, accent),
                    child: const Text('应用主题'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _swatch(int index, Color swatch, int selectedRgb) {
    final color = swatch.withAlpha(0xFF);
    final selected = (color.toARGB32() & 0xFFFFFF) == selectedRgb;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .10),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Material(
        color: color,
        shape: CircleBorder(
          side: BorderSide(
            color: selected ? scheme.onSurface : Colors.transparent,
            width: 3,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('theme-swatch-$index'),
          customBorder: const CircleBorder(),
          onTap: () => setState(() => _hsv = HSVColor.fromColor(color)),
          child: selected
              ? Icon(
                  Icons.check_rounded,
                  size: 19,
                  color: color.computeLuminance() > .45
                      ? Colors.black
                      : Colors.white,
                )
              : const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.label, required this.colors});

  final String label;
  final PaletteColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 76,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.ink.withValues(alpha: .10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: colors.accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.ink,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: colors.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: colors.header,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '课程表 · 考试',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.muted,
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SaturationValuePad extends StatelessWidget {
  const _SaturationValuePad({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;

        void update(Offset position) {
          final saturation = (position.dx / width).clamp(0.0, 1.0).toDouble();
          final value = (1 - position.dy / height).clamp(0.0, 1.0).toDouble();
          onChanged(hsv.withSaturation(saturation).withValue(value));
        }

        return GestureDetector(
          key: const ValueKey('theme-sv-pad'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => update(details.localPosition),
          onPanDown: (details) => update(details.localPosition),
          onPanStart: (details) => update(details.localPosition),
          onPanUpdate: (details) => update(details.localPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(painter: _SaturationValuePainter(hsv.hue)),
                ),
                Positioned(
                  left: (hsv.saturation * width - 10)
                      .clamp(0.0, width - 20)
                      .toDouble(),
                  top: ((1 - hsv.value) * height - 10)
                      .clamp(0.0, height - 20)
                      .toDouble(),
                  child: IgnorePointer(
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: hsv.toColor(),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: .28),
                            blurRadius: 5,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SaturationValuePainter extends CustomPainter {
  const _SaturationValuePainter(this.hue);

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()..color = HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [Colors.white, Colors.white.withValues(alpha: 0)],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SaturationValuePainter oldDelegate) =>
      oldDelegate.hue != hue;
}

class _HueBar extends StatelessWidget {
  const _HueBar({required this.hue, required this.onChanged});

  final double hue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;

        void update(Offset position) {
          final next = (position.dx / width * 360)
              .clamp(0.0, 359.999)
              .toDouble();
          onChanged(next);
        }

        return GestureDetector(
          key: const ValueKey('theme-hue-bar'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => update(details.localPosition),
          onPanDown: (details) => update(details.localPosition),
          onPanStart: (details) => update(details.localPosition),
          onPanUpdate: (details) => update(details.localPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CustomPaint(painter: _HuePainter()),
                ),
                Positioned(
                  left: (hue / 360 * width - 9)
                      .clamp(0.0, width - 18)
                      .toDouble(),
                  top: (height - 26) / 2,
                  child: IgnorePointer(
                    child: Container(
                      width: 18,
                      height: 26,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: Colors.black12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: .25),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Container(
                          width: 10,
                          height: 18,
                          decoration: BoxDecoration(
                            color: HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HuePainter extends CustomPainter {
  const _HuePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final colors = [
      for (var i = 0; i <= 6; i++)
        HSLColor.fromAHSL(1, i * 60.0, 1, .55).toColor(),
    ];
    canvas.drawRect(
      rect,
      Paint()..shader = LinearGradient(colors: colors).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_HuePainter oldDelegate) => false;
}
