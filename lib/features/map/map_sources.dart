/// Credits from assets/map/style.json and the active radar response.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/glass.dart';
import '../../app/language.dart';
import '../../app/minimal.dart';
import '../recording/free_recording.dart';
import '../recording/position.dart';
import '../weather/radar.dart';
import 'map_layers.dart';
import 'route_layers.dart';

/// Visible attribution and single entry point to the source licences: the copyright line and
/// "ⓘ Fonti"; only "ⓘ Fonti", a 44 pt target, in less than 56 pt of height (a raised panel on a
/// small phone or with large text, see `MapWithPanel`). Both open the same sheet.
class MapSources extends ConsumerWidget {
  const MapSources({super.key, this.includeRadar = true});
  final bool includeRadar;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = context.words('Sources', 'Fonti');
    final sources = _CreditChip(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.info_outline, color: Colors.white70, size: 13),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxHeight < 56;
        return Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: TextButton(
            style: TextButton.styleFrom(
              minimumSize: compact ? const Size.square(44) : const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              useSafeArea: true,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => _Sources(includeRadar),
            ),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.35,
              child: compact
                  ? Semantics(
                      label: context.words(
                        'Map sources: © OpenMapTiles, © OpenStreetMap contributors',
                        'Fonti della mappa: © OpenMapTiles, © OpenStreetMap contributors',
                      ),
                      excludeSemantics: true,
                      child: sources,
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Flexible(
                          child: _CreditChip(
                            child: Text(
                              '© OpenMapTiles · © OpenStreetMap contributors',
                              style: TextStyle(color: Colors.white, fontSize: 10, height: 1.1),
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        sources,
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _CreditChip extends StatelessWidget {
  const _CreditChip({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: const Color(0xee20272c),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.white24),
    ),
    child: child,
  );
}

class _Sources extends ConsumerWidget {
  const _Sources(this.includeRadar);
  final bool includeRadar;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layers = ref.watch(mapLayersProvider);
    final radar = ref.watch(radarProvider.select((r) => r.answer?.value?.data));
    final scheme = Theme.of(context).colorScheme;
    final engine = kIsWeb
        ? 'GL JS'
        : 'Native ${defaultTargetPlatform == TargetPlatform.iOS ? 'iOS' : 'Android'}';
    final close = MaterialLocalizations.of(context).closeButtonLabel;
    Widget row(IconData icon, String name, String detail, String link) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(9),
        child: Icon(icon, color: scheme.primary),
      ),
      title: Text(name, style: Minimal.label),
      subtitle: Text(detail, style: Minimal.note(context)),
      trailing: const Icon(Icons.open_in_new, size: 16),
      onTap: () async {
        final uri = Uri.tryParse(link);
        if (uri != null &&
            uri.scheme == 'https' &&
            await launchUrl(uri, webOnlyWindowName: '_blank')) {
          return;
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: SelectableText(link)));
        }
      },
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.words('Map sources', 'Fonti della mappa'),
                    style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1),
                  ),
                ),
                const CloseButton(),
              ],
            ),
            Text(
              context.words('The data behind ARET.', 'I dati che rendono possibile ARET.'),
              style: Minimal.note(context),
            ),
            const SizedBox(height: 12),
            Minimal.rule,
            row(
              Icons.map_outlined,
              'OpenStreetMap',
              '© contributors · ODbL 1.0',
              'https://www.openstreetmap.org/copyright',
            ),
            Minimal.rule,
            row(
              Icons.layers_outlined,
              'OpenMapTiles',
              context.words('Basemap · CC BY 4.0', 'Cartografia di base · CC BY 4.0'),
              'https://github.com/openmaptiles/openmaptiles/blob/master/LICENSE.md',
            ),
            Minimal.rule,
            row(
              Icons.terrain,
              'TINITALY / INGV',
              context.words('Elevation · CC BY 4.0', 'Altimetria · CC BY 4.0'),
              'https://doi.org/10.13127/tinitaly/1.1',
            ),
            Minimal.rule,
            if (layers.routes) ...[
              row(
                Icons.route_outlined,
                context.words('Trails', 'Sentieri'),
                '© OpenStreetMap contributors · ODbL 1.0',
                'https://www.openstreetmap.org/copyright',
              ),
              Minimal.rule,
            ],
            if (includeRadar && layers.radar && radar != null) ...[
              row(Icons.radar, radar.attribution, radar.license, radar.url),
              Minimal.rule,
            ],
            row(
              Icons.menu_book_outlined,
              'MapLibre $engine',
              kIsWeb ? 'BSD 3-Clause' : 'BSD 2-Clause',
              kIsWeb
                  ? 'https://github.com/maplibre/maplibre-gl-js/blob/main/LICENSE.txt'
                  : 'https://github.com/maplibre/maplibre-native/blob/main/LICENSE.md',
            ),
            Minimal.rule,
            const SizedBox(height: 24),
            FilledButton.tonal(onPressed: () => Navigator.pop(context), child: Text(close)),
          ],
        ),
      ),
    );
  }
}

/// Keep the crosshair reachable even when layer toggles collapse to a menu.
class LiveMapCredits extends ConsumerWidget {
  const LiveMapCredits({super.key, required this.layers, this.includeRadar = true});
  final RouteLayers? Function() layers;
  final bool includeRadar;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    children: [
      Expanded(child: MapSources(includeRadar: includeRadar)),
      Padding(
        padding: const EdgeInsets.only(right: 11),
        child: Glass(
          control: true,
          child: IconButton(
            style: IconButton.styleFrom(
              minimumSize: const Size.square(46),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              highlightColor: Colors.transparent,
              splashFactory: NoSplash.splashFactory,
            ),
            icon: Icon(
              Icons.my_location,
              semanticLabel: context.words('My location', 'La mia posizione'),
            ),
            onPressed: () {
              final here = ref.read(userPositionProvider.notifier).recent;
              final denied = ref.read(recordingProvider).error == 'permission';
              final controller = layers();
              if (!denied &&
                  here != null &&
                  here.latitude.isFinite &&
                  here.longitude.isFinite &&
                  controller != null) {
                controller.centerPosition(here);
                return;
              }
              final message = denied
                  ? context.words(
                      'Location access denied. Check Settings.',
                      'Accesso alla posizione negato. Controlla le impostazioni.',
                    )
                  : controller == null
                  ? context.words('Map loading…', 'Caricamento mappa…')
                  : kIsWeb
                  ? context.words(
                      'Location unavailable on the web.',
                      'Posizione non disponibile sul web.',
                    )
                  : context.words(
                      'No GPS fix. Check location access.',
                      'Posizione GPS non disponibile. Controlla i permessi.',
                    );
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(message)));
            },
          ),
        ),
      ),
    ],
  );
}
