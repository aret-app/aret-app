import 'package:aret/app/config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads the flavour', () {
    expect(parseFlavor('dev'), Flavor.dev);
    expect(parseFlavor('prod'), Flavor.prod);
    expect(() => parseFlavor('staging'), throwsArgumentError);
  });

  test('names the builds so they are never confused', () {
    const dev = AppConfig(flavor: Flavor.dev, apiBaseUrl: AppConfig.localStack);
    const prod = AppConfig(flavor: Flavor.prod, apiBaseUrl: 'https://api.example.org');
    expect((dev.appName, dev.isDev), ('Aret Dev', true));
    expect((prod.appName, prod.isDev), ('Aret', false));
  });

  test('a plain build is a dev build against the production server', () {
    final config = AppConfig.fromEnvironment();
    expect(config.flavor, Flavor.dev);
    expect(config.apiBaseUrl, 'https://api.aret.dev');
    expect(config.weatherAdvice, isFalse, reason: 'the departure suggestion fails closed');
  });

  test('accepts only http(s) backend addresses, without trailing slashes', () {
    expect(normaliseBaseUrl(' http://192.168.1.20:8080/ '), 'http://192.168.1.20:8080');
    expect(normaliseBaseUrl('https://beta.example.org//'), 'https://beta.example.org');
    expect(normaliseBaseUrl('ftp://example.org'), isNull);
    expect(normaliseBaseUrl('not a url'), isNull);
    expect(normaliseBaseUrl(''), isNull);
  });
}
