/// Turning API failures into something to show.
library;

import 'package:dio/dio.dart';

/// The problem+json `detail` of a failed call (RFC 9457), or a short reason.
String describeApiError(Object error, {bool italian = false}) {
  if (error is! DioException) {
    return italian ? 'Si è verificato un errore.' : 'Something went wrong.';
  }
  final response = error.response;
  final data = response?.data;
  final status = response?.statusCode;
  final responseLanguage = response?.headers['content-language']?.firstOrNull?.trim().toLowerCase();
  final target = italian ? 'it' : 'en';
  final matches = responseLanguage == target || (responseLanguage?.startsWith('$target-') ?? false);
  final detail = data is Map && data['detail'] is String ? data['detail'] as String : null;
  if (detail != null && detail.isNotEmpty && (matches || (!italian && responseLanguage == null))) {
    return detail;
  }
  if (italian && status == 400 && detail == 'q must be 2 to 100 characters') {
    return 'Inserisci da 2 a 100 caratteri per la ricerca.';
  }
  if (status == 422 && error.requestOptions.path.startsWith('/api/places/v1/plan')) {
    return italian
        ? 'Nessun percorso collega i punti. Spostali vicino a un sentiero o controlla il limite di difficoltà.'
        : 'No route joins the points. Move them closer to a path or check the difficulty limit.';
  }
  if (status == 503 && error.requestOptions.path.startsWith('/api/places/v1/plan')) {
    return italian
        ? 'Pianificazione non disponibile al momento. Riprova più tardi.'
        : 'Planning is unavailable right now. Try again later.';
  }
  if (status == 404) {
    return italian
        ? 'Il contenuto richiesto non è disponibile.'
        : 'The requested content is unavailable.';
  }
  if (status == 429) {
    return italian
        ? 'Troppe richieste. Attendi un momento e riprova.'
        : 'Too many requests: wait a moment and try again.';
  }
  if (status != null) {
    return italian
        ? 'Il server ha risposto con HTTP $status.'
        : 'The server answered HTTP $status.';
  }
  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.sendTimeout =>
      italian ? 'Il server non ha risposto in tempo.' : 'The server took too long to answer.',
    _ => italian ? 'Impossibile raggiungere il server.' : 'Can\'t reach the server.',
  };
}
