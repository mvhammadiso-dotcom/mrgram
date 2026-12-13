import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import 'glass.dart';

/// Aylanadigan tanlov g'ildiragi (iOS uslubidagi), tanlangan qator ortida shisha chiziq
class GlassWheel extends StatelessWidget {
  const GlassWheel({
    super.key,
    required this.controller,
    required this.count,
    required this.label,
    required this.onChanged,
    this.height = 180,
    this.fontSize = 18,
    this.frame = true,
  });
  final FixedExtentScrollController controller;
  final int count;
  final String Function(int) label;
  final ValueChanged<int> onChanged;
  final double height;
  final double fontSize;
  final bool frame;

  @override
  Widget build(BuildContext context) {
    final wheel = ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: 40,
      diameterRatio: 1.5,
      perspective: 0.004,
      overAndUnderCenterOpacity: 0.38,
      physics: const FixedExtentScrollPhysics(),
      onSelectedItemChanged: (i) {
        HapticFeedback.selectionClick();
        onChanged(i);
      },
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: count,
        builder: (context, i) => Center(
          child: Text(
            label(i),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600, color: context.fg),
          ),
        ),
      ),
    );
    return SizedBox(
      height: height,
      child: frame ? WheelFrame(child: wheel) : wheel,
    );
  }
}

/// Tanlangan qator ortidagi shisha chiziq
class WheelFrame extends StatelessWidget {
  const WheelFrame({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      IgnorePointer(
        child: Glass(radius: 14, shadow: false, strength: 1.4, child: const SizedBox(height: 42, width: double.infinity)),
      ),
      child,
    ],
  );
}

List<String> monthNames(BuildContext context) => switch (AppScope.read(context).lang) {
  'ru' => const ['Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'],
  'en' => const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'],
  _ => const ['Yanvar', 'Fevral', 'Mart', 'Aprel', 'May', 'Iyun', 'Iyul', 'Avgust', 'Sentabr', 'Oktabr', 'Noyabr', 'Dekabr'],
};

/// Sana tanlash: kun | oy | yil g'ildiraklari
class DateWheels extends StatefulWidget {
  const DateWheels({super.key, required this.initial, required this.onChanged});
  final DateTime initial;
  final ValueChanged<DateTime> onChanged;
  @override
  State<DateWheels> createState() => _DateWheelsState();
}

class _DateWheelsState extends State<DateWheels> {
  final _now = DateTime.now();
  late int _d = widget.initial.day, _m = widget.initial.month, _y = widget.initial.year;
  late final _dayC = FixedExtentScrollController(initialItem: _d - 1);
  late final _monthC = FixedExtentScrollController(initialItem: _m - 1);
  late final _yearC = FixedExtentScrollController(initialItem: _now.year - _y);

  @override
  void dispose() {
    _dayC.dispose();
    _monthC.dispose();
    _yearC.dispose();
    super.dispose();
  }

  void _emit() {
    // 31-fevral kabi kun bo'lmasin: oyning oxirgi kuniga tushiriladi
    final last = DateTime(_y, _m + 1, 0).day;
    widget.onChanged(DateTime(_y, _m, _d > last ? last : _d));
  }

  @override
  Widget build(BuildContext context) {
    final months = monthNames(context);
    Widget head(String s) => Center(
      child: Text(s, style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
    );
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: head(context.t('day'))),
            Expanded(flex: 2, child: head(context.t('month'))),
            Expanded(flex: 2, child: head(context.t('year'))),
          ],
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 180,
          child: WheelFrame(
            child: Row(
              children: [
                Expanded(
                  child: GlassWheel(
                    frame: false,
                    controller: _dayC,
                    count: 31,
                    label: (i) => '${i + 1}',
                    onChanged: (i) {
                      _d = i + 1;
                      _emit();
                    },
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: GlassWheel(
                    frame: false,
                    controller: _monthC,
                    count: 12,
                    label: (i) => months[i],
                    onChanged: (i) {
                      _m = i + 1;
                      _emit();
                    },
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: GlassWheel(
                    frame: false,
                    controller: _yearC,
                    count: _now.year - 1900 + 1,
                    label: (i) => '${_now.year - i}',
                    onChanged: (i) {
                      _y = _now.year - i;
                      _emit();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
