import 'dart:io';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:campo/api.dart';
import 'package:campo/controlador.dart';
import 'package:campo/datos/base_local.dart';
import 'package:campo/push.dart';
import 'package:campo/servicios/almacen_seguro.dart';
import 'package:campo/sesion.dart';

class AlmacenMemoria implements AlmacenSeguro {
  final Map<String, String> datos = {};

  @override
  Future<String?> leer(String clave) async => datos[clave];

  @override
  Future<void> guardar(String clave, String valor) async {
    datos[clave] = valor;
  }

  @override
  Future<void> eliminar(String clave) async {
    datos.remove(clave);
  }
}

class AuthFalso extends FlutterAppAuth {
  final Future<TokenResponse> Function(TokenRequest request)? alRenovar;
  int renovaciones = 0;

  AuthFalso({this.alRenovar});

  @override
  Future<TokenResponse> token(TokenRequest request) async {
    renovaciones++;
    if (alRenovar != null) {
      return alRenovar!(request);
    }
    return TokenResponse(
      'access-renovado',
      'refresh-rotado',
      DateTime.now().add(const Duration(minutes: 10)),
      null,
      null,
      null,
      null,
    );
  }
}

class PushSilencioso extends Push {
  PushSilencioso() : super((_) {}, (_) {});
  @override
  Future<void> cerrarSesion() async {}
}

class ControladorSyncEspia extends Controlador {
  int sincronizaciones = 0;
  ControladorSyncEspia(Sesion sesion)
    : super(
        sesion,
        Api(sesion),
        Directory.systemTemp,
        notificaciones: PushSilencioso(),
      );

  @override
  Future<void> sincronizar() async {
    sincronizaciones++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'AlmacenSeguroNativo lee, guarda y elimina usando FlutterSecureStorage',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      const almacen = AlmacenSeguroNativo();
      expect(await almacen.leer('refresh_token'), isNull);
      await almacen.guardar('refresh_token', 'secreto-123');
      expect(await almacen.leer('refresh_token'), 'secreto-123');
      await almacen.eliminar('refresh_token');
      expect(await almacen.leer('refresh_token'), isNull);
    },
  );

  test(
    'Sesion restaura refreshToken desde AlmacenSeguro, renueva accessToken y rota el refreshToken',
    () async {
      final db = await abrirBase(
        ruta: inMemoryDatabasePath,
        fabrica: databaseFactoryFfi,
      );
      addTearDown(db.close);
      await db.insert('sesion', {
        'clave': 'ultima',
        'sub': 'tecnico-1',
        'nombre': 'Ana Campo',
      });
      final almacen = AlmacenMemoria()
        ..datos[Sesion.claveRefresh] = 'refresh-inicial';
      final auth = AuthFalso();
      final sesion = Sesion(db, almacen: almacen, auth: auth);

      await sesion.restaurar();
      expect(sesion.activa, isTrue);
      expect(sesion.conectada, isFalse);
      expect(sesion.tieneRefresh, isTrue);

      final filas = await db.query('sesion');
      expect(filas.single.containsKey('refreshToken'), isFalse);

      final renovado = await sesion.intentarRenovar();
      expect(renovado, isTrue);
      expect(sesion.conectada, isTrue);
      expect(auth.renovaciones, 1);
      expect(almacen.datos[Sesion.claveRefresh], 'refresh-rotado');
      expect(await sesion.obtenerToken(), 'access-renovado');
    },
  );

  test(
    'Error de red al renovar conserva refreshToken en AlmacenSeguro para reintentar luego',
    () async {
      final db = await abrirBase(
        ruta: inMemoryDatabasePath,
        fabrica: databaseFactoryFfi,
      );
      addTearDown(db.close);
      await db.insert('sesion', {
        'clave': 'ultima',
        'sub': 'tecnico-1',
        'nombre': 'Ana Campo',
      });
      final almacen = AlmacenMemoria()
        ..datos[Sesion.claveRefresh] = 'refresh-valido';
      final auth = AuthFalso(
        alRenovar: (_) async => throw const SocketException('Sin red'),
      );
      final sesion = Sesion(db, almacen: almacen, auth: auth);

      await sesion.restaurar();
      final renovado = await sesion.intentarRenovar();
      expect(renovado, isFalse);
      expect(sesion.conectada, isFalse);
      expect(sesion.tieneRefresh, isTrue);
      expect(almacen.datos[Sesion.claveRefresh], 'refresh-valido');
    },
  );

  test(
    'Token revocado o expirado al renovar elimina refreshToken de AlmacenSeguro',
    () async {
      final db = await abrirBase(
        ruta: inMemoryDatabasePath,
        fabrica: databaseFactoryFfi,
      );
      addTearDown(db.close);
      await db.insert('sesion', {
        'clave': 'ultima',
        'sub': 'tecnico-1',
        'nombre': 'Ana Campo',
      });
      final almacen = AlmacenMemoria()
        ..datos[Sesion.claveRefresh] = 'refresh-revocado';
      final auth = AuthFalso(
        alRenovar: (_) async => throw Exception('invalid_grant'),
      );
      final sesion = Sesion(db, almacen: almacen, auth: auth);

      await sesion.restaurar();
      final renovado = await sesion.intentarRenovar();
      expect(renovado, isFalse);
      expect(sesion.conectada, isFalse);
      expect(sesion.tieneRefresh, isFalse);
      expect(almacen.datos.containsKey(Sesion.claveRefresh), isFalse);
    },
  );

  test('Cerrar sesion elimina refreshToken de AlmacenSeguro', () async {
    final db = await abrirBase(
      ruta: inMemoryDatabasePath,
      fabrica: databaseFactoryFfi,
    );
    addTearDown(db.close);
    await db.insert('sesion', {
      'clave': 'ultima',
      'sub': 'tecnico-1',
      'nombre': 'Ana Campo',
    });
    final almacen = AlmacenMemoria()
      ..datos[Sesion.claveRefresh] = 'refresh-activo';
    final sesion = Sesion(db, almacen: almacen, auth: AuthFalso());

    await sesion.restaurar();
    await sesion.cerrar();
    expect(sesion.activa, isFalse);
    expect(sesion.tieneRefresh, isFalse);
    expect(almacen.datos.containsKey(Sesion.claveRefresh), isFalse);
  });

  test(
    'Controlador reconecta con refreshToken y dispara sincronizacion automatica',
    () async {
      final db = await abrirBase(
        ruta: inMemoryDatabasePath,
        fabrica: databaseFactoryFfi,
      );
      addTearDown(db.close);
      await db.insert('sesion', {
        'clave': 'ultima',
        'sub': 'tecnico-1',
        'nombre': 'Ana Campo',
      });
      final almacen = AlmacenMemoria()
        ..datos[Sesion.claveRefresh] = 'refresh-inicial';
      final sesion = Sesion(db, almacen: almacen, auth: AuthFalso());
      await sesion.restaurar();

      final c = ControladorSyncEspia(sesion);
      addTearDown(c.dispose);
      await c.reconectarYSincronizar();
      expect(sesion.conectada, isTrue);
      expect(c.sincronizaciones, 1);
    },
  );
}
