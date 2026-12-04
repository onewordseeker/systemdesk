import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/screens/sd_icons.dart';
import 'package:flutter_hbb/screens/sd_kit.dart';
import 'package:flutter_hbb/screens/sd_tone.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';

/// What the uninstall window asks of the app. The real one talks to the Rust side (`sd_uninstall.rs`); a test gives its own.
abstract class SdUninstallBackend {
  /// Starts the removal; "running" or "error:<why>".
  Future<String> start(bool deleteConfig);

  /// "running", "done" or "error:<why>".
  Future<String> status();
}

class SdUninstallNative implements SdUninstallBackend {
  const SdUninstallNative();

  @override
  Future<String> start(bool deleteConfig) => bind.mainGetCommon(key: 'sd-uninstall-start:${deleteConfig ? 'delete' : 'keep'}');

  @override
  Future<String> status() => bind.mainGetCommon(key: 'sd-uninstall-status');
}

/// The uninstall of SystemDesk on Windows: one window with four steps (Confirm, Configuration, Removing, Finish) instead of a console window.
/// "Delete configuration" removes the ID, the options, the address book and the history, and the unattended access settings; the registration record of the
/// computer always stays (see `sd_uninstall.rs`).
class SdUninstallWizard extends StatefulWidget {
  const SdUninstallWizard({
    super.key,
    this.backend = const SdUninstallNative(),
    this.onFinish,
    this.onClose,
    this.onMinimize,
    this.draggable = false,
    this.tick = const Duration(milliseconds: 120),
    this.settle = const Duration(milliseconds: 650),
  });

  final SdUninstallBackend backend;

  /// the Finish button
  final VoidCallback? onFinish;

  /// Cancel, the close button of the title bar and Close after an error
  final VoidCallback? onClose;
  final VoidCallback? onMinimize;

  /// the title bar moves the window
  final bool draggable;

  /// how often the progress moves (and, every third time, the state of the removal is asked)
  final Duration tick;

  /// the pause between "done" and the Finish step
  final Duration settle;

  @override
  State<SdUninstallWizard> createState() => _SdUninstallWizardState();
}

const _kSteps = ['Confirm', 'Configuration', 'Removing', 'Finish'];

class _SdUninstallWizardState extends State<SdUninstallWizard> {
  int _step = 0;
  int _dir = 1;
  bool _delete = false;
  double _progress = 0;
  String? _error;
  Timer? _timer;
  int _ticks = 0;
  bool _asking = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _go(int to) {
    setState(() {
      _dir = to >= _step ? 1 : -1;
      _step = to;
    });
  }

  Future<void> _uninstall() async {
    _timer?.cancel();
    setState(() {
      _dir = 1;
      _step = 2;
      _progress = 0;
      _error = null;
      _ticks = 0;
    });
    String started;
    try {
      started = await widget.backend.start(_delete);
    } catch (e) {
      started = 'error:$e';
    }
    if (!mounted) return;
    if (started.startsWith('error:')) {
      setState(() => _error = started.substring(6));
      return;
    }
    _timer = Timer.periodic(widget.tick, (_) => _onTick());
  }

  void _onTick() {
    if (!mounted) return;
    setState(() => _progress += (0.92 - _progress) * 0.04);
    _ticks++;
    if (_ticks % 3 == 0) _poll();
  }

  Future<void> _poll() async {
    if (_asking) return;
    _asking = true;
    String s;
    try {
      s = await widget.backend.status();
    } catch (e) {
      s = 'error:$e';
    }
    _asking = false;
    if (!mounted) return;
    if (s == 'done') {
      _timer?.cancel();
      setState(() => _progress = 1);
      await Future<void>.delayed(widget.settle);
      if (mounted) _go(3);
    } else if (s.startsWith('error:')) {
      _timer?.cancel();
      setState(() => _error = s.substring(6));
    }
  }

  String get _stepText {
    if (_progress < 0.28) return 'Stopping the background service';
    if (_progress < 0.58) return 'Removing program files';
    if (_progress < 0.82) return 'Removing shortcuts and entries';
    if (_delete && _progress < 0.96) return 'Deleting your configuration';
    return 'Finishing up';
  }

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    return Material(
      color: t.bg,
      child: Column(
        children: [
          _TitleBar(onMinimize: widget.onMinimize, onClose: widget.onClose, draggable: widget.draggable),
          _StepBar(step: _step),
          Expanded(
            child: ClipRect(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(position: Tween(begin: Offset(0.05 * _dir, 0), end: Offset.zero).animate(anim), child: child),
                ),
                child: KeyedSubtree(key: ValueKey('sd-uninstall-step-$_step-${_error != null}'), child: _panel(t)),
              ),
            ),
          ),
          _Footer(t: t, children: _buttons()),
        ],
      ),
    );
  }

  Widget _panel(SdSkin t) {
    switch (_step) {
      case 0:
        return const _ConfirmPanel();
      case 1:
        return _ConfigPanel(delete: _delete, onToggle: () => setState(() => _delete = !_delete));
      case 2:
        return _error != null ? _FailedPanel(reason: _error!) : _RemovingPanel(progress: _progress, text: _stepText);
      default:
        return _FinishPanel(deleted: _delete);
    }
  }

  List<Widget> _buttons() {
    switch (_step) {
      case 0:
        return [
          SdButton(key: const ValueKey('sd-uninstall-cancel'), label: 'Cancel', onTap: widget.onClose),
          SdButton(key: const ValueKey('sd-uninstall-next'), label: 'Next', kind: SdBtnKind.gold, onTap: () => _go(1)),
        ];
      case 1:
        return [
          SdButton(key: const ValueKey('sd-uninstall-back'), label: 'Back', onTap: () => _go(0)),
          SdButton(key: const ValueKey('sd-uninstall-go'), label: 'Uninstall', kind: SdBtnKind.bad, onTap: _uninstall),
        ];
      case 2:
        if (_error == null) return const [];
        return [
          SdButton(key: const ValueKey('sd-uninstall-close'), label: 'Close', onTap: widget.onClose),
          SdButton(key: const ValueKey('sd-uninstall-retry'), label: 'Try again', kind: SdBtnKind.gold, onTap: _uninstall),
        ];
      default:
        return [SdButton(key: const ValueKey('sd-uninstall-finish'), label: 'Finish', kind: SdBtnKind.gold, onTap: widget.onFinish)];
    }
  }
}

/// the real logo on the dark rounded tile of the app
class _LogoTile extends StatelessWidget {
  const _LogoTile();

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    return SdBox(
      radius: 14,
      color: t.navyA,
      width: 56,
      height: 56,
      alignment: Alignment.center,
      child: SvgPicture.asset('assets/logo_white.svg', width: 34, colorFilter: ColorFilter.mode(t.navyInk, BlendMode.srcIn)),
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar({this.onMinimize, this.onClose, this.draggable = false});
  final VoidCallback? onMinimize, onClose;
  final bool draggable;

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    Widget label = Row(
      children: [
        const SizedBox(width: 14),
        SvgPicture.asset('assets/logo_white.svg', width: 22, colorFilter: ColorFilter.mode(t.ink, BlendMode.srcIn)),
        const SizedBox(width: 10),
        Expanded(child: Text('Uninstall SystemDesk', style: sdTs(12.5, FontWeight.w400, t.mut))),
      ],
    );
    if (draggable) label = DragToMoveArea(child: label);
    Widget glyph(String body, VoidCallback? tap, String key) => MouseRegion(
          cursor: tap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
          child: GestureDetector(
            key: ValueKey(key),
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            child: SizedBox(width: 44, height: 40, child: Center(child: SdIcon(body, size: 14, color: t.mut, stroke: 1.8))),
          ),
        );
    return Container(
      height: 40,
      decoration: BoxDecoration(color: t.chrome, border: Border(bottom: BorderSide(color: t.line))),
      child: Row(children: [
        Expanded(child: label),
        glyph('<path d="M5 12h14"/>', onMinimize, 'sd-uninstall-minimize'),
        glyph(SdIcons.close, onClose, 'sd-uninstall-x'),
      ]),
    );
  }
}

class _StepBar extends StatelessWidget {
  const _StepBar({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    final items = <Widget>[];
    for (var i = 0; i < _kSteps.length; i++) {
      final done = i < step, current = i == step;
      items.add(Row(mainAxisSize: MainAxisSize.min, children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: current ? t.goldB : (done ? t.ink : Colors.transparent),
            border: Border.all(color: current ? t.goldB : (done ? t.ink : t.line2), width: 1.5),
          ),
          child: done
              ? SdIcon(SdIcons.check, size: 12, color: t.bg, stroke: 2.4)
              : Text('${i + 1}', style: sdTs(11.5, FontWeight.w500, current ? t.goldInk : t.mut)),
        ),
        const SizedBox(width: 8),
        Text(_kSteps[i], style: sdTs(12.5, FontWeight.w400, current || done ? t.ink : t.mut)),
      ]));
      if (i < _kSteps.length - 1) {
        items.add(Expanded(
          child: Container(
            height: 2,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(color: t.line, borderRadius: BorderRadius.circular(2)),
            alignment: Alignment.centerLeft,
            child: AnimatedFractionallySizedBox(
              duration: const Duration(milliseconds: 350),
              widthFactor: i < step ? 1 : 0,
              heightFactor: 1,
              child: Container(decoration: BoxDecoration(color: t.ink, borderRadius: BorderRadius.circular(2))),
            ),
          ),
        ));
      }
    }
    return Padding(padding: const EdgeInsets.fromLTRB(28, 18, 28, 0), child: Row(children: items));
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.t, required this.children});
  final SdSkin t;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final spaced = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) spaced.add(const SizedBox(width: 10));
      spaced.add(children[i]);
    }
    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(color: t.chrome, border: Border(top: BorderSide(color: t.line))),
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: spaced),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: sdTs(22, FontWeight.w600, SdSkin.of(context).ink, ls: -0.22, lh: 1.25));
}

class _Body extends StatelessWidget {
  const _Body(this.text, {this.center = false});
  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) =>
      Text(text, textAlign: center ? TextAlign.center : TextAlign.start, style: sdTs(14, FontWeight.w400, SdSkin.of(context).mut, lh: 1.55));
}

class _ConfirmPanel extends StatelessWidget {
  const _ConfirmPanel();

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    Widget row(String icon, String text, {bool first = false}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: first ? null : Border(top: BorderSide(color: t.line))),
          child: Row(children: [
            SdBox(radius: 9, color: t.chip, width: 32, height: 32, alignment: Alignment.center, child: SdIcon(icon, size: 17, color: t.ink, stroke: 1.8)),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: sdTs(14, FontWeight.w400, t.ink, lh: 1.45))),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _LogoTile(),
        const SizedBox(height: 16),
        const _Title('Uninstall SystemDesk?'),
        const SizedBox(height: 6),
        const _Body('SystemDesk will be removed from this computer. This is what happens:'),
        const SizedBox(height: 14),
        row(SdIcons.unlink, 'Open remote sessions end', first: true),
        row(SdIcons.power, 'The background service stops'),
        row(SdIcons.trash, 'Program files and shortcuts are removed'),
      ]),
    );
  }
}

class _ConfigPanel extends StatelessWidget {
  const _ConfigPanel({required this.delete, required this.onToggle});
  final bool delete;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    final accent = delete ? t.bad : t.ok;
    Widget tile(String icon, String label) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: delete ? t.bad.withOpacity(0.10) : t.chip, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            SdIcon(icon, size: 17, color: delete ? t.bad : t.ink, stroke: 1.8),
            const SizedBox(width: 10),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: sdTs(13.5, FontWeight.w400, delete ? t.bad : t.ink))),
            SdIcon(delete ? SdIcons.trash : SdIcons.check, size: 16, color: accent, stroke: 2),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Title('Your configuration'),
        const SizedBox(height: 6),
        const _Body('Choose what happens to the settings SystemDesk saved on this computer.'),
        const SizedBox(height: 16),
        SdBox(
          radius: 12,
          borderColor: t.line,
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: const ValueKey('sd-uninstall-delete-config'),
                behavior: HitTestBehavior.opaque,
                onTap: onToggle,
                child: Row(children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: delete ? t.goldB : t.bg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: delete ? t.goldB : t.line2, width: 1.5),
                    ),
                    child: delete ? SdIcon(SdIcons.check, size: 14, color: t.goldInk, stroke: 2.6) : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Also delete my configuration', style: sdTs(15, FontWeight.w500, t.ink))),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(color: accent.withOpacity(0.13), borderRadius: BorderRadius.circular(99)),
                    child: Text(delete ? 'WILL BE DELETED' : 'KEPT', style: sdTs(11, FontWeight.w600, accent, ls: 0.66)),
                  ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 8, 0, 12),
              child: Text(
                delete ? 'Everything below is deleted from this computer and cannot be restored.' : 'Your settings stay on this computer. A later install picks up where you left off.',
                style: sdTs(13, FontWeight.w400, t.mut, lh: 1.5),
              ),
            ),
            LayoutBuilder(builder: (context, c) {
              final wide = c.maxWidth >= 400;
              final w = wide ? (c.maxWidth - 8) / 2 : c.maxWidth;
              return Wrap(spacing: 8, runSpacing: 8, children: [
                SizedBox(width: w, child: tile(SdIcons.user, 'ID and alias')),
                SizedBox(width: w, child: tile(SdIcons.sliders, 'Preferences')),
                SizedBox(width: w, child: tile(SdIcons.list, 'Address book, history')),
                SizedBox(width: w, child: tile(SdIcons.shieldLock, 'Unattended access')),
              ]);
            }),
          ]),
        ),
        const SizedBox(height: 12),
        Row(children: [
          SdIcon(SdIcons.lock, size: 15, color: t.mut, stroke: 1.8),
          const SizedBox(width: 7),
          Expanded(child: Text('This computer stays registered to your account either way.', style: sdTs(12.5, FontWeight.w400, t.mut))),
        ]),
      ]),
    );
  }
}

class _RemovingPanel extends StatelessWidget {
  const _RemovingPanel({required this.progress, required this.text});
  final double progress;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 44, 28, 0),
      child: Column(children: [
        const _LogoTile(),
        const SizedBox(height: 18),
        const _Title('Removing SystemDesk…'),
        const SizedBox(height: 4),
        Text(text, key: const ValueKey('sd-uninstall-step-text'), style: sdTs(14, FontWeight.w400, t.mut)),
        const SizedBox(height: 22),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(key: const ValueKey('sd-uninstall-bar'), value: progress, minHeight: 6, backgroundColor: t.chip, valueColor: AlwaysStoppedAnimation(t.goldB)),
        ),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerRight, child: Text('${(progress * 100).round()}%', style: sdTs(12, FontWeight.w400, t.mut, figures: true))),
      ]),
    );
  }
}

class _FailedPanel extends StatelessWidget {
  const _FailedPanel({required this.reason});
  final String reason;

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 44, 28, 0),
      child: Column(children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: t.bad.withOpacity(0.13)),
          child: SdIcon(SdIcons.alertTriangle, size: 28, color: t.bad, stroke: 1.8),
        ),
        const SizedBox(height: 18),
        const _Title('SystemDesk could not be removed'),
        const SizedBox(height: 6),
        const _Body('Windows did not allow the change. Try again and choose Yes when Windows asks for permission.', center: true),
        const SizedBox(height: 10),
        Text(reason, key: const ValueKey('sd-uninstall-reason'), maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: sdTs(12, FontWeight.w400, t.mut)),
      ]),
    );
  }
}

class _FinishPanel extends StatelessWidget {
  const _FinishPanel({required this.deleted});
  final bool deleted;

  @override
  Widget build(BuildContext context) {
    final t = SdSkin.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 44, 28, 0),
      child: Column(children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: t.ok.withOpacity(0.14)),
          child: SdIcon(SdIcons.check, size: 28, color: t.ok, stroke: 2.2),
        ),
        const SizedBox(height: 18),
        const _Title('SystemDesk was removed'),
        const SizedBox(height: 4),
        Text(deleted ? 'Your configuration was deleted.' : 'Your configuration was kept.', key: const ValueKey('sd-uninstall-result'), style: sdTs(14, FontWeight.w400, t.mut)),
        const SizedBox(height: 14),
        Text('You can install SystemDesk again any time from the website.', textAlign: TextAlign.center, style: sdTs(13, FontWeight.w400, t.mut)),
      ]),
    );
  }
}

/// The window the app opens for `--uninstall`.
class SdUninstallPage extends StatelessWidget {
  const SdUninstallPage({super.key});

  Future<void> _close() async {
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {}
    exit(0);
  }

  @override
  Widget build(BuildContext context) {
    return SdUninstallWizard(
      draggable: true,
      onFinish: _close,
      onClose: _close,
      onMinimize: () => windowManager.minimize(),
    );
  }
}
