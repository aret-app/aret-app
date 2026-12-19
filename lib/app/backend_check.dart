/// Dev builds only: whether the backend answers, and a banner saying what to do when it doesn't.
///
/// Dev builds start on the production server; set to the local stack on the developer's Mac
/// (`127.0.0.1:8080`), a phone reaches only itself at `127.0.0.1`, so it needs the Mac's Wi-Fi address
/// (and the bridge, README "Run it on an iPhone"): the banner says so instead of failing silently.
library;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/language.dart';
import 'providers.dart';

/// Whether this runs on a phone or tablet (where `127.0.0.1` is the device, not the Mac).
final onPhoneProvider = Provider<bool>(
  (ref) =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android),
);

/// Whether the backend in use answers its health check (checked again when the address changes).
final backendReachableProvider = FutureProvider<bool>((ref) async {
  final dio = ref.watch(dioProvider);
  try {
    final response = await dio.get<Object?>(
      '/api/places/health',
      options: Options(
        sendTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 4),
        validateStatus: (_) => true,
      ),
    );
    return response.statusCode == 200;
  } on DioException {
    return false;
  }
});

/// Whether [address] is the device itself.
bool isLoopback(String address) {
  final host = Uri.tryParse(address)?.host ?? '';
  return host == '127.0.0.1' || host == 'localhost' || host == '::1';
}

/// What the banner says when the backend at [address] doesn't answer.
String unreachableHint(String address, {required bool onPhone, bool italian = false}) {
  if (italian) {
    if (onPhone && isLoopback(address)) {
      return 'Sul telefono ${Uri.parse(address).host} indica il telefono stesso. Usa l’indirizzo Wi-Fi del Mac con il bridge, ad esempio http://192.168.1.x:8090.';
    }
    return onPhone
        ? 'Controlla che il backend e il bridge siano attivi e che Mac e telefono siano sulla stessa rete Wi-Fi.'
        : 'Verifica lo stack locale (aret-backend: docker compose up -d).';
  }
  if (onPhone && isLoopback(address)) {
    return 'On a phone, ${Uri.parse(address).host} is the phone itself. Use your Mac\'s Wi-Fi '
        'address with the bridge, e.g. http://192.168.1.x:8090 (README: "Run it on an iPhone").';
  }
  return onPhone
      ? 'Is the stack running, the bridge on, and the phone on the same Wi-Fi as the Mac?'
      : 'Is the local stack running (aret-backend: docker compose up -d)?';
}

/// In dev builds, a banner above everything while the backend doesn't answer.
class BackendCheck extends ConsumerWidget {
  const BackendCheck({super.key, required this.child, required this.onSetAddress});

  final Widget child;

  /// Opens the screen where the address is set (Me → Developer tools).
  final VoidCallback onSetAddress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(appConfigProvider).isDev) return child;
    final reachable = ref.watch(backendReachableProvider);
    if (reachable.value != false) return child;
    final address = ref.watch(apiBaseUrlProvider);
    final onPhone = ref.watch(onPhoneProvider);
    return Column(
      children: [
        Material(
          child: SafeArea(
            bottom: false,
            child: MaterialBanner(
              leading: const Icon(Icons.cloud_off),
              // At most a third of the screen, also with large text on a small phone
              content: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height / 3),
                child: SingleChildScrollView(
                  child: Text(
                    '${context.words('Can\'t reach the backend at', 'Backend irraggiungibile su')} $address. '
                    '${unreachableHint(address, onPhone: onPhone, italian: context.italian)}',
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => ref.invalidate(backendReachableProvider),
                  child: Text(context.words('Retry', 'Riprova')),
                ),
                FilledButton(
                  onPressed: onSetAddress,
                  child: Text(context.words('Set address', 'Imposta indirizzo')),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
