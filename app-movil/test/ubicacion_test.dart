import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:campo/api.dart';
import 'package:campo/controlador.dart';
import 'package:campo/datos/base_local.dart';
import 'package:campo/pantallas/incidencia.dart';
import 'package:campo/push.dart';
import 'package:campo/servicios/ubicacion.dart';
import 'package:campo/sesion.dart';

Position _posicion(double lat, double lon, {double precision = 12.4}) =>
    Position(
      longitude: lon,
      latitude: lat,
      timestamp: DateTime.utc(2026, 12, 19),
      accuracy: precision,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

class PushPrueba extends Push {
  PushPrueba() : super((_) {}, (_) {});
}

class GeolocatorFalso extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => _posicion(-17.78332, -63.18215, precision: 8.2);
}

void main() {
  sqfliteFfiInit();

  group('Coordenadas y adjuntarUbicacion', () {
    test(
      'Formatea coordenadas para UI y descripcion sin superar 1000 chars',
      () {
        const coords = Coordenadas(
          latitud: -17.78332,
          longitud: -63.18215,
          precisionMetros: 12.4,
        );
        expect(coords.textoUi, 'Lat: -17.7833, Lon: -63.1822 (±12 m)');
        expect(coords.etiquetaDescripcion, '[GPS: -17.78332, -63.18215]');
        expect(
          adjuntarUbicacion('  Manchas en hojas  ', null),
          'Manchas en hojas',
        );
        expect(
          adjuntarUbicacion('Manchas en hojas', coords),
          'Manchas en hojas\n[GPS: -17.78332, -63.18215]',
        );

        final textoLargo = 'A' * 995;
        final resultado = adjuntarUbicacion(textoLargo, coords);
        expect(resultado.length, lessThanOrEqualTo(maxLongitudDescripcion));
        expect(resultado.endsWith('\n[GPS: -17.78332, -63.18215]'), isTrue);
      },
    );
  });

  group('ServicioUbicacion', () {
    test('Devuelve coordenadas cuando el permiso ya esta concedido', () async {
      final servicio = ServicioUbicacion(
        servicioHabilitado: () async => true,
        verificarPermiso: () async => LocationPermission.whileInUse,
        posicionActual: (_) async => _posicion(-17.78332, -63.18215),
        ultimaPosicion: () async => null,
      );
      final coords = await servicio.obtenerActual();
      expect(coords, isNotNull);
      expect(coords!.latitud, closeTo(-17.78332, 0.00001));
      expect(coords.longitud, closeTo(-63.18215, 0.00001));
      expect(coords.precisionMetros, closeTo(12.4, 0.01));
    });

    test(
      'Solicita permiso si esta denegado y devuelve coordenadas si se concede',
      () async {
        var solicitado = false;
        final servicio = ServicioUbicacion(
          servicioHabilitado: () async => true,
          verificarPermiso: () async => LocationPermission.denied,
          solicitarPermiso: () async {
            solicitado = true;
            return LocationPermission.always;
          },
          posicionActual: (_) async => _posicion(-17.7, -63.1, precision: 5),
          ultimaPosicion: () async => null,
        );
        final coords = await servicio.obtenerActual();
        expect(solicitado, isTrue);
        expect(coords?.latitud, -17.7);
      },
    );

    test(
      'Devuelve null sin lanzar excepcion si el permiso es denegado',
      () async {
        final servicio = ServicioUbicacion(
          servicioHabilitado: () async => true,
          verificarPermiso: () async => LocationPermission.denied,
          solicitarPermiso: () async => LocationPermission.deniedForever,
        );
        expect(await servicio.obtenerActual(), isNull);
      },
    );

    test(
      'Devuelve null si el servicio de ubicacion esta deshabilitado',
      () async {
        final servicio = ServicioUbicacion(
          servicioHabilitado: () async => false,
        );
        expect(await servicio.obtenerActual(), isNull);
      },
    );

    test(
      'Usa ultima posicion conocida si posicionActual expira por timeout',
      () async {
        final servicio = ServicioUbicacion(
          servicioHabilitado: () async => true,
          verificarPermiso: () async => LocationPermission.whileInUse,
          posicionActual: (_) async => throw TimeoutException('GPS lento'),
          ultimaPosicion: () async => _posicion(-17.8, -63.2, precision: 25),
        );
        final coords = await servicio.obtenerActual();
        expect(coords, isNotNull);
        expect(coords!.latitud, -17.8);
        expect(coords.precisionMetros, 25);
      },
    );

    test('Devuelve null si fallan posicion actual y ultima posicion', () async {
      final servicio = ServicioUbicacion(
        servicioHabilitado: () async => true,
        verificarPermiso: () async => LocationPermission.whileInUse,
        posicionActual: (_) async => throw Exception('Sin senal'),
        ultimaPosicion: () async => throw Exception('Sin cache'),
      );
      expect(await servicio.obtenerActual(), isNull);
    });

    test('Constructor por defecto delega en GeolocatorPlatform', () async {
      final anterior = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = GeolocatorFalso();
      addTearDown(() => GeolocatorPlatform.instance = anterior);

      final coords = await ServicioUbicacion().obtenerActual();
      expect(coords, isNotNull);
      expect(coords!.latitud, closeTo(-17.78332, 0.00001));
    });
  });

  group('Integracion GPS en pantalla Incidencia', () {
    testWidgets('Captura y muestra coordenadas GPS al abrir Incidencia', (
      tester,
    ) async {
      final recursos = await tester.runAsync(() async {
        final db = await abrirBase(
          ruta: inMemoryDatabasePath,
          fabrica: databaseFactoryFfi,
        );
        final sesion = Sesion(db);
        final servicio = ServicioUbicacion(
          servicioHabilitado: () async => true,
          verificarPermiso: () async => LocationPermission.whileInUse,
          posicionActual: (_) async =>
              _posicion(-17.78332, -63.18215, precision: 12),
        );
        final c = Controlador(
          sesion,
          Api(sesion),
          Directory.systemTemp,
          notificaciones: PushPrueba(),
          servicioUbicacion: servicio,
        );
        return (db: db, c: c);
      });
      addTearDown(() async {
        recursos!.c.dispose();
        await recursos.db.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Incidencia(controlador: recursos!.c)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Capturar ubicación GPS'), findsOneWidget);
      expect(find.text('Lat: -17.7833, Lon: -63.1822 (±12 m)'), findsOneWidget);
    });

    testWidgets('Muestra aviso discreto cuando GPS no esta disponible', (
      tester,
    ) async {
      final recursos = await tester.runAsync(() async {
        final db = await abrirBase(
          ruta: inMemoryDatabasePath,
          fabrica: databaseFactoryFfi,
        );
        final sesion = Sesion(db);
        final servicio = ServicioUbicacion(
          servicioHabilitado: () async => false,
        );
        final c = Controlador(
          sesion,
          Api(sesion),
          Directory.systemTemp,
          notificaciones: PushPrueba(),
          servicioUbicacion: servicio,
        );
        return (db: db, c: c);
      });
      addTearDown(() async {
        recursos!.c.dispose();
        await recursos.db.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Incidencia(controlador: recursos!.c)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Ubicación GPS no disponible. Puedes guardar la incidencia normalmente.',
        ),
        findsOneWidget,
      );
    });
  });
}
