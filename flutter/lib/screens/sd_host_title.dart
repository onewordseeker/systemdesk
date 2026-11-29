import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/screens/sd_cm_window.dart';
import 'package:flutter_hbb/screens/sd_shell.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

/// The words in the title bar of the host window: a request that waits, or a connection that is going.
String sdHostTitle({required bool connected}) => connected ? 'Active Session' : 'Incoming Connection Request';

/// Which of the two the title says: that of the computer on view when the window holds more than one ([selectedAccepted], null when none is on view),
/// else "connected" as soon as any connection is accepted.
bool sdHostTitleConnected({required Iterable<bool> accepted, bool? selectedAccepted}) => selectedAccepted ?? sdCmShouldBeCompact(accepted);

/// The title of the host window (next to its icon): it says what the window is for, and changes when the request is accepted, or when another tab
/// (a request, a connection) is brought up.
class SdHostTitleBrand extends StatelessWidget {
  const SdHostTitleBrand({super.key});

  @override
  Widget build(BuildContext context) {
    final model = Provider.of<ServerModel>(context);
    return Obx(() {
      final tabs = model.tabController.state.value;
      final key = tabs.selected >= 0 && tabs.selected < tabs.tabs.length ? tabs.tabs[tabs.selected].key : null;
      final on = key == null ? null : model.clients.firstWhereOrNull((c) => c.id.toString() == key);
      final connected = sdHostTitleConnected(accepted: model.clients.map((c) => c.authorized), selectedAccepted: on?.authorized);
      return SdTitleBrand(strong: true, title: translate(sdHostTitle(connected: connected)));
    });
  }
}
