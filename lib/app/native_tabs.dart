/// Standard iPhone tab bar hosted in the shell, without a second navigation stack.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Only registered on systems with native Liquid Glass.
Future<bool> hasNativeTabs() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
  try {
    return await const MethodChannel('aret/tabs').invokeMethod<bool>('available') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// One channel per platform view, including after rotating through the rail layout.
class NativeTabs extends StatefulWidget {
  const NativeTabs({
    super.key,
    required this.labels,
    required this.active,
    required this.supported,
    required this.onSelect,
    required this.scheme,
  });
  final List<String> labels;
  final int active;
  final bool supported;
  final ValueChanged<int> onSelect;
  final ColorScheme scheme;
  @override
  State<NativeTabs> createState() => _NativeTabsState();
}

class _NativeTabsState extends State<NativeTabs> {
  MethodChannel? _channel;
  Map<String, Object> get _options => {
    'labels': widget.labels,
    'active': widget.active,
    'supported': widget.supported,
    'accent': widget.scheme.primary.toARGB32(),
    'dark': widget.scheme.brightness == Brightness.dark,
  };
  @override
  void didUpdateWidget(NativeTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.scheme != widget.scheme ||
        oldWidget.supported != widget.supported ||
        !listEquals(oldWidget.labels, widget.labels)) {
      _channel?.invokeMethod<void>('update', _options);
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UiKitView(
    viewType: 'aret/tabs',
    creationParams: _options,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: (id) {
      if (!mounted) return;
      final channel = _channel = MethodChannel('aret/tabs/$id');
      channel.setMethodCallHandler((call) async {
        if (mounted && call.method == 'select') widget.onSelect(call.arguments as int);
      });
      channel.invokeMethod<void>('update', _options);
    },
  );
}
