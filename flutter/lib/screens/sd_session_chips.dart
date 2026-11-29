import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/screens/sd_toolbar.dart';
import 'package:flutter_hbb/screens/sd_tone.dart';
import 'package:get/get.dart';

/// How the connection is made and how fast it is ("Relay · 106 ms · Encrypted"), as one small pill in the top bar of the session window, at the right
/// end, next to the window buttons. It used to float over the other computer's screen at the lower right, where the host window of that computer
/// docks, and covered its buttons. It takes no clicks. [full] adds "Encrypted" (left out when the window is narrow).
class SdLinkPill extends StatelessWidget {
  const SdLinkPill({super.key, required this.id, required this.ffi, this.full = true});
  final String id;
  final FFI ffi;
  final bool full;

  @override
  Widget build(BuildContext context) {
    final tag = ConnectionTypeState.tag(id);
    final type = Get.isRegistered<ConnectionType>(tag: tag) ? Get.find<ConnectionType>(tag: tag) : null;
    if (type == null) return const SizedBox.shrink();
    return Obx(() {
      if (!type.isValid()) return const SizedBox.shrink();
      final direct = type.direct.value == ConnectionType.strDirect;
      final secure = type.secure.value == ConnectionType.strSecure;
      return AnimatedBuilder(
        animation: ffi.qualityMonitorModel,
        builder: (context, _) => SdLinkPillView(direct: direct, secure: secure, delay: ffi.qualityMonitorModel.data.delay, full: full),
      );
    });
  }
}

/// What [SdLinkPill] draws, given the facts (so it can be tried without a connection).
class SdLinkPillView extends StatelessWidget {
  const SdLinkPillView({super.key, required this.direct, required this.secure, this.delay, this.full = true});
  final bool direct, secure, full;
  final String? delay;

  /// "Relay · 106 ms · Encrypted"
  String get text {
    final timed = delay != null && delay!.isNotEmpty;
    return [
      direct ? 'Direct' : 'Relay',
      if (timed) '$delay ms',
      if (full) (secure ? 'Encrypted' : 'Not encrypted'),
    ].join(' ${String.fromCharCode(0x00B7)} ');
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        key: const ValueKey('sd-link-pill'),
        height: 26,
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: ShapeDecoration(
          color: const Color(0x0DFFFFFF),
          shape: const StadiumBorder(side: BorderSide(color: SdToolbar.hairline)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: const BoxDecoration(shape: BoxShape.circle, color: SdRemoteTabs.led)),
          const SizedBox(width: 8),
          Text(text, maxLines: 1, style: sdTs(12.5, FontWeight.w400, SdRemoteTabs.ink, figures: true)),
        ]),
      ),
    );
  }
}

class SdChip extends StatelessWidget {
  const SdChip({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: ShapeDecoration(
        color: const Color(0xD10E1422),
        shape: const StadiumBorder(side: BorderSide(color: SdToolbar.hairline)),
      ),
      child: DefaultTextStyle(
        style: sdTs(13, FontWeight.w400, SdToolbar.ink),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 10), children[i]],
        ]),
      ),
    );
  }
}
