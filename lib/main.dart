import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  runApp(const MyApp());
}

// ---------------------------------------------------------------------------
// Палитра
// ---------------------------------------------------------------------------

const _bg0 = Color(0xFF0A101C);
const _bg1 = Color(0xFF14203A);
const _ink = Color(0xFF1A1205);

// Заполнение
const _amber = Color(0xFFFFB020);
const _orange = Color(0xFFFF6B35);
const _teal = Color(0xFF2DD4BF);
const _tealDark = Color(0xFF0EA5A0);

// Откачка
const _blue = Color(0xFF60A5FA);
const _indigo = Color(0xFF6366F1);
const _purple = Color(0xFFC084FC);
const _violet = Color(0xFF8B5CF6);

const _danger = Color(0xFFFF6B6B);

Color _a(Color c, double opacity) => c.withAlpha((opacity * 255).round());

// Коэффициенты перевода (мм на м³) для двух резервуаров
const double mmPerM3Small = 1603 / 2608.214; // E-323....E-334
const double mmPerM3Large = 10487 / 6663; // E-322

// Одна бочка = 44 мм уровня в E-323…E-334.
// Объём бочки (м³) одинаков для обоих резервуаров, поэтому
// в E-322 одной бочке соответствует 44 * (mmPerM3Large / mmPerM3Small) ≈ 112,7 мм.
const double barrelLevelSmallMm = 44;
const double barrelVolumeM3 = barrelLevelSmallMm / mmPerM3Small;

// ---------------------------------------------------------------------------
// Режимы расчёта
// ---------------------------------------------------------------------------

enum CalcMode { fill, drain }

extension on CalcMode {
  bool get isFill => this == CalcMode.fill;

  // Основной акцент режима
  Color get c1 => isFill ? _amber : _blue;
  Color get c2 => isFill ? _orange : _indigo;

  // Акцент для второго резервуара
  Color get tank2c1 => isFill ? _teal : _purple;
  Color get tank2c2 => isFill ? _tealDark : _violet;

  String get label => isFill ? 'Заполнение' : 'Откачка';
  IconData get icon =>
      isFill ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded;
  String get subtitle =>
      isFill ? 'Расчёт времени заполнения' : 'Расчёт времени откачки';
  String get rateLabel => isFill ? 'Скорость поступления' : 'Скорость откачки';
  IconData get rateIcon => isFill ? Icons.speed_rounded : Icons.speed_rounded;
}

// ---------------------------------------------------------------------------
// App
// ---------------------------------------------------------------------------

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Уровень',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: _amber,
        scaffoldBackgroundColor: _bg0,
      ),
      home: const FuelTankTimeCalculator(),
    );
  }
}

// ---------------------------------------------------------------------------
// Модель
// ---------------------------------------------------------------------------

class TankResult {
  final String time;
  final String dayLabel;
  final String duration;
  final int barrels; // целое число бочек, округление вниз

  const TankResult({
    required this.time,
    required this.dayLabel,
    required this.duration,
    required this.barrels,
  });
}

// ---------------------------------------------------------------------------
// Экран
// ---------------------------------------------------------------------------

class FuelTankTimeCalculator extends StatefulWidget {
  const FuelTankTimeCalculator({super.key});

  @override
  State<FuelTankTimeCalculator> createState() => _FuelTankTimeCalculatorState();
}

class _FuelTankTimeCalculatorState extends State<FuelTankTimeCalculator>
    with SingleTickerProviderStateMixin {
  final _currentCtrl = TextEditingController();
  final _inflowCtrl = TextEditingController();
  final _targetCtrl = TextEditingController();

  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  )..repeat();

  CalcMode _mode = CalcMode.fill;
  TankResult? _small;
  TankResult? _large;
  String _error = '';
  bool _isCalculating = false;

  @override
  void dispose() {
    _wave.dispose();
    _currentCtrl.dispose();
    _inflowCtrl.dispose();
    _targetCtrl.dispose();
    super.dispose();
  }

  double? _parse(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

  /// Доля заполнения для визуализации.
  /// Заполнение: текущий / целевой. Откачка: целевой / текущий (что останется).
  double get _fill {
    final cur = _parse(_currentCtrl.text);
    final tgt = _parse(_targetCtrl.text);
    if (cur == null || tgt == null || cur < 0 || tgt < 0) return 0;
    if (_mode.isFill) {
      if (tgt <= 0) return 0;
      return (cur / tgt).clamp(0.0, 1.0);
    } else {
      if (cur <= 0) return 0;
      return (tgt / cur).clamp(0.0, 1.0);
    }
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  String _formatDuration(double hours) {
    final total = (hours * 60).round();
    return '${total ~/ 60} ч ${_two(total % 60)} мин';
  }

  String _dayLabel(DateTime now, DateTime done) {
    final d0 = DateTime(now.year, now.month, now.day);
    final d1 = DateTime(done.year, done.month, done.day);
    final diff = d1.difference(d0).inDays;
    if (diff == 0) return 'сегодня';
    if (diff == 1) return 'завтра';
    return '${_two(done.day)}.${_two(done.month)}';
  }

  TankResult _calc(
    double levelDiff,
    double mmPerM3,
    double rate,
    DateTime now,
  ) {
    final volume = levelDiff / mmPerM3;
    final hours = volume / rate;
    final done = now.add(Duration(milliseconds: (hours * 3600000).round()));
    return TankResult(
      time: '${_two(done.hour)}:${_two(done.minute)}',
      dayLabel: _dayLabel(now, done),
      duration: _formatDuration(hours),
      // небольшая добавка защищает от ошибок double (например 1.9999999 вместо 2)
      barrels: (volume / barrelVolumeM3 + 1e-9).floor(),
    );
  }

  void _setMode(CalcMode mode) {
    if (mode == _mode) return;
    HapticFeedback.selectionClick();
    setState(() {
      _mode = mode;
      _small = null;
      _large = null;
      _error = '';
    });
  }

  void _reset() {
    HapticFeedback.selectionClick();
    setState(() {
      _currentCtrl.clear();
      _inflowCtrl.clear();
      _targetCtrl.clear();
      _small = null;
      _large = null;
      _error = '';
    });
  }

  Future<void> _calculate() async {
    FocusScope.of(context).unfocus();
    HapticFeedback.lightImpact();
    final mode = _mode;
    setState(() {
      _isCalculating = true;
      _error = '';
      _small = null;
      _large = null;
    });

    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;

    try {
      if (_currentCtrl.text.trim().isEmpty ||
          _inflowCtrl.text.trim().isEmpty ||
          _targetCtrl.text.trim().isEmpty) {
        throw 'Заполните все поля';
      }
      final cur = _parse(_currentCtrl.text);
      final rate = _parse(_inflowCtrl.text);
      final tgt = _parse(_targetCtrl.text);
      if (cur == null || rate == null || tgt == null) {
        throw 'Введите корректные числа';
      }

      if (mode.isFill) {
        if (tgt <= cur) throw 'Целевой уровень должен быть выше текущего';
        if (rate <= 0) throw 'Скорость поступления должна быть положительной';
      } else {
        if (tgt >= cur) throw 'Целевой уровень должен быть ниже текущего';
        if (tgt < 0) throw 'Целевой уровень не может быть отрицательным';
        if (rate <= 0) throw 'Скорость откачки должна быть положительной';
      }

      final now = DateTime.now();
      final diff = (tgt - cur).abs();
      setState(() {
        _small = _calc(diff, mmPerM3Small, rate, now);
        _large = _calc(diff, mmPerM3Large, rate, now);
      });
      HapticFeedback.mediumImpact();
    } catch (e) {
      setState(() => _error = e.toString());
      HapticFeedback.heavyImpact();
    } finally {
      if (mounted) setState(() => _isCalculating = false);
    }
  }

  // -------------------------------------------------------------------------
  // UI
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_bg1, _bg0],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(),
                    const SizedBox(height: 20),
                    _ModeSwitch(mode: _mode, onChanged: _setMode),
                    const SizedBox(height: 14),
                    _buildInputCard(),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOut,
                      alignment: Alignment.topCenter,
                      child: _buildOutput(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final pct = (_fill * 100).round();
    final badge = _mode.isFill ? '$pct% от цели' : 'Останется $pct%';
    return Row(
      children: [
        SizedBox(
          width: 84,
          height: 104,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: _fill),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (context, fill, _) => AnimatedBuilder(
              animation: _wave,
              builder: (context, _) => CustomPaint(
                painter: _TankPainter(
                  fill: fill,
                  phase: _wave.value * 2 * math.pi,
                  c1: _mode.c1,
                  c2: _mode.c2,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Уровень',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Text(
                  _mode.subtitle,
                  key: ValueKey(_mode),
                  style: TextStyle(fontSize: 14, color: _a(Colors.white, 0.6)),
                ),
              ),
              const SizedBox(height: 10),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: _fill > 0 ? 1 : 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _a(_mode.c1, 0.15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _mode.c1,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInputCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _a(Colors.white, 0.05),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: _a(Colors.white, 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'ПАРАМЕТРЫ',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: _a(Colors.white, 0.5),
                ),
              ),
              const Spacer(),
              InkResponse(
                onTap: _reset,
                radius: 20,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.refresh_rounded,
                    size: 20,
                    color: _a(Colors.white, 0.5),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _InputField(
            controller: _currentCtrl,
            label: 'Текущий уровень',
            unit: 'мм',
            icon: Icons.straighten_rounded,
            accent: _mode.c1,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          _InputField(
            controller: _inflowCtrl,
            label: _mode.rateLabel,
            unit: 'м³/ч',
            icon: _mode.rateIcon,
            accent: _mode.c1,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          _InputField(
            controller: _targetCtrl,
            label: 'Целевой уровень',
            unit: 'мм',
            icon: Icons.flag_rounded,
            accent: _mode.c1,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 20),
          _GradientButton(
            loading: _isCalculating,
            c1: _mode.c1,
            c2: _mode.c2,
            onTap: _isCalculating ? null : _calculate,
          ),
        ],
      ),
    );
  }

  Widget _buildOutput() {
    if (_error.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: _FadeIn(
          key: ValueKey(_error),
          duration: const Duration(milliseconds: 300),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _a(_danger, 0.12),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _a(_danger, 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, color: _danger),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _error,
                    style: const TextStyle(
                      color: Color(0xFFFFB4B4),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_small == null || _large == null) {
      return const SizedBox(width: double.infinity);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        children: [
          _FadeIn(
            key: ValueKey('s-${_mode.name}-${_small!.time}'),
            duration: const Duration(milliseconds: 450),
            child: _ResultCard(
              title: 'E-323 … E-334',
              mode: _mode,
              result: _small!,
              c1: _mode.c1,
              c2: _mode.c2,
            ),
          ),
          const SizedBox(height: 12),
          _FadeIn(
            key: ValueKey('l-${_mode.name}-${_large!.time}'),
            duration: const Duration(milliseconds: 700),
            child: _ResultCard(
              title: 'E-322',
              mode: _mode,
              result: _large!,
              c1: _mode.tank2c1,
              c2: _mode.tank2c2,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Переключатель режима
// ---------------------------------------------------------------------------

class _ModeSwitch extends StatelessWidget {
  final CalcMode mode;
  final ValueChanged<CalcMode> onChanged;

  const _ModeSwitch({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _a(Colors.white, 0.06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _a(Colors.white, 0.08)),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            alignment: mode.isFill
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [mode.c1, mode.c2]),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: _a(mode.c2, 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final m in CalcMode.values)
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => onChanged(m),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            m.icon,
                            size: 20,
                            color: m == mode ? _ink : _a(Colors.white, 0.6),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            m.label,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: m == mode ? _ink : _a(Colors.white, 0.6),
                            ),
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
    );
  }
}

// ---------------------------------------------------------------------------
// Поле ввода
// ---------------------------------------------------------------------------

class _InputField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String unit;
  final IconData icon;
  final Color accent;
  final ValueChanged<String>? onChanged;

  const _InputField({
    required this.controller,
    required this.label,
    required this.unit,
    required this.icon,
    required this.accent,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color color, [double w = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: color, width: w),
        );

    return TextField(
      controller: controller,
      onChanged: onChanged,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      cursorColor: accent,
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: _a(Colors.white, 0.55)),
        floatingLabelStyle: TextStyle(color: accent),
        prefixIcon: Icon(icon, size: 20, color: _a(Colors.white, 0.55)),
        suffixText: unit,
        suffixStyle: TextStyle(
          fontWeight: FontWeight.w600,
          color: _a(Colors.white, 0.45),
        ),
        filled: true,
        fillColor: _a(Colors.white, 0.06),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 18,
        ),
        enabledBorder: border(Colors.transparent),
        border: border(Colors.transparent),
        focusedBorder: border(accent, 1.5),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Кнопка
// ---------------------------------------------------------------------------

class _GradientButton extends StatelessWidget {
  final bool loading;
  final Color c1;
  final Color c2;
  final VoidCallback? onTap;

  const _GradientButton({
    required this.loading,
    required this.c1,
    required this.c2,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: loading ? 0.75 : 1,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [c1, c2]),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: _a(c2, 0.4),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: SizedBox(
              height: 56,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: loading
                      ? const SizedBox(
                          key: ValueKey('loader'),
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: _ink,
                          ),
                        )
                      : const Row(
                          key: ValueKey('label'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.bolt_rounded, color: _ink, size: 22),
                            SizedBox(width: 8),
                            Text(
                              'Рассчитать',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                                color: _ink,
                              ),
                            ),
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
}

// ---------------------------------------------------------------------------
// Карточка результата
// ---------------------------------------------------------------------------

class _ResultCard extends StatelessWidget {
  final String title;
  final CalcMode mode;
  final TankResult result;
  final Color c1;
  final Color c2;

  const _ResultCard({
    required this.title,
    required this.mode,
    required this.result,
    required this.c1,
    required this.c2,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_a(c1, 0.16), _a(c2, 0.04)],
        ),
        border: Border.all(color: _a(c1, 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [c1, c2]),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: _a(c1, 0.18),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  result.dayLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'ВРЕМЯ ДОСТИЖЕНИЯ',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.3,
              color: _a(Colors.white, 0.5),
            ),
          ),
          const SizedBox(height: 2),
          ShaderMask(
            shaderCallback: (rect) =>
                LinearGradient(colors: [c1, c2]).createShader(rect),
            child: Text(
              result.time,
              style: const TextStyle(
                fontSize: 52,
                height: 1.1,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  icon: Icons.timer_outlined,
                  label: 'Через',
                  value: result.duration,
                  color: c1,
                ),
              ),
              // const SizedBox(width: 12),
              // Expanded(
              //   child: _Stat(
              //     icon: Icons.oil_barrel_outlined,
              //     label: mode.isFill ? 'Вагонов' : 'Вагонов',
              //     value: '${result.barrels} шт',
              //     color: c1,
              //   ),
              // ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  const _Stat({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _a(Colors.black, 0.2),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      color: _a(Colors.white, 0.5),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Анимированный резервуар
// ---------------------------------------------------------------------------

class _TankPainter extends CustomPainter {
  final double fill; // 0..1
  final double phase; // 0..2π
  final Color c1;
  final Color c2;

  _TankPainter({
    required this.fill,
    required this.phase,
    required this.c1,
    required this.c2,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(22),
    );

    canvas.drawRRect(rrect, Paint()..color = _a(Colors.white, 0.06));

    canvas.save();
    canvas.clipRRect(rrect);

    if (fill > 0) {
      final level = size.height * (1 - fill);
      final amp = 4.0 * (fill < 0.04 ? fill / 0.04 : 1.0);

      Path wave(double shift) {
        final path = Path()..moveTo(0, size.height);
        for (double x = 0; x <= size.width; x += 2) {
          final y =
              level +
              math.sin((x / size.width) * 2 * math.pi + phase + shift) * amp;
          path.lineTo(x, y);
        }
        path
          ..lineTo(size.width, size.height)
          ..close();
        return path;
      }

      canvas.drawPath(wave(math.pi), Paint()..color = _a(c1, 0.35));

      canvas.drawPath(
        wave(0),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c1, c2],
          ).createShader(Offset.zero & size),
      );
    }

    canvas.restore();

    final tick = Paint()
      ..color = _a(Colors.white, 0.28)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (final f in [0.25, 0.5, 0.75]) {
      final y = size.height * f;
      canvas.drawLine(
        Offset(size.width - 16, y),
        Offset(size.width - 6, y),
        tick,
      );
    }

    canvas.drawRRect(
      rrect.deflate(0.75),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = _a(Colors.white, 0.22),
    );
  }

  @override
  bool shouldRepaint(covariant _TankPainter old) =>
      old.fill != fill || old.phase != phase || old.c1 != c1 || old.c2 != c2;
}

// ---------------------------------------------------------------------------
// Анимация появления
// ---------------------------------------------------------------------------

class _FadeIn extends StatelessWidget {
  final Widget child;
  final Duration duration;

  const _FadeIn({super.key, required this.child, required this.duration});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
