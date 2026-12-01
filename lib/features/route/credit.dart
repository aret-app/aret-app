/// The credit under route cards, from the answer's data info.
library;

import '../../api/generated/aret_api.dart';

/// `© OpenStreetMap contributors (ODbL-1.0) · elevation … · times DIN 33466, no breaks`.
String routeCredit(DataInfo data) => [
  '${data.attribution} (${data.license})',
  'elevation ${data.elevation ?? 'TINITALY/INGV, CC BY 4.0'}',
  'times DIN 33466, no breaks',
].join(' · ');
