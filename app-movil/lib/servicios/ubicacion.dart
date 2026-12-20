import 'package:geolocator/geolocator.dart';

const maxLongitudDescripcion = 1000;

class Coordenadas {
  final double latitud;
  final double longitud;
  final double precisionMetros;

  const Coordenadas({
    required this.latitud,
    required this.longitud,
    required this.precisionMetros,
  });

  String get textoUi =>
      'Lat: ${latitud.toStringAsFixed(4)}, Lon: ${longitud.toStringAsFixed(4)} (±${precisionMetros.round()} m)';

  String get etiquetaDescripcion =>
      '[GPS: ${latitud.toStringAsFixed(5)}, ${longitud.toStringAsFixed(5)}]';
}

String adjuntarUbicacion(String descripcion, Coordenadas? coordenadas) {
  final base = descripcion.trim();
  if (coordenadas == null) {
    return base;
  }
  final sufijo = '\n${coordenadas.etiquetaDescripcion}';
  if (base.length + sufijo.length <= maxLongitudDescripcion) {
    return '$base$sufijo';
  }
  final limite = maxLongitudDescripcion - sufijo.length;
  return '${base.substring(0, limite).trimRight()}$sufijo';
}

class ServicioUbicacion {
  final Future<bool> Function() _servicioHabilitado;
  final Future<LocationPermission> Function() _verificarPermiso;
  final Future<LocationPermission> Function() _solicitarPermiso;
  final Future<Position> Function(Duration tiempoLimite) _posicionActual;
  final Future<Position?> Function() _ultimaPosicion;

  ServicioUbicacion({
    Future<bool> Function()? servicioHabilitado,
    Future<LocationPermission> Function()? verificarPermiso,
    Future<LocationPermission> Function()? solicitarPermiso,
    Future<Position> Function(Duration tiempoLimite)? posicionActual,
    Future<Position?> Function()? ultimaPosicion,
  }) : _servicioHabilitado =
           servicioHabilitado ?? Geolocator.isLocationServiceEnabled,
       _verificarPermiso = verificarPermiso ?? Geolocator.checkPermission,
       _solicitarPermiso = solicitarPermiso ?? Geolocator.requestPermission,
       _posicionActual = posicionActual ?? _obtenerPosicionNativa,
       _ultimaPosicion = ultimaPosicion ?? Geolocator.getLastKnownPosition;

  static Future<Position> _obtenerPosicionNativa(Duration tiempoLimite) =>
      Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: tiempoLimite,
        ),
      );

  Future<Coordenadas?> obtenerActual({
    Duration tiempoLimite = const Duration(seconds: 5),
  }) async {
    try {
      if (!await _servicioHabilitado()) {
        return null;
      }
      var permiso = await _verificarPermiso();
      if (permiso == LocationPermission.denied) {
        permiso = await _solicitarPermiso();
      }
      if (permiso != LocationPermission.always &&
          permiso != LocationPermission.whileInUse) {
        return null;
      }
      try {
        final actual = await _posicionActual(tiempoLimite);
        return _aCoordenadas(actual);
      } catch (_) {
        final ultima = await _ultimaPosicion();
        return ultima == null ? null : _aCoordenadas(ultima);
      }
    } catch (_) {
      return null;
    }
  }

  Coordenadas _aCoordenadas(Position posicion) => Coordenadas(
    latitud: posicion.latitude,
    longitud: posicion.longitude,
    precisionMetros: posicion.accuracy,
  );
}
