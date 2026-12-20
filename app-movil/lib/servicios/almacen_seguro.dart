import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class AlmacenSeguro {
  Future<String?> leer(String clave);
  Future<void> guardar(String clave, String valor);
  Future<void> eliminar(String clave);
}

class AlmacenSeguroNativo implements AlmacenSeguro {
  final FlutterSecureStorage _almacen;

  const AlmacenSeguroNativo([
    FlutterSecureStorage almacen = const FlutterSecureStorage(),
  ]) : _almacen = almacen;

  @override
  Future<String?> leer(String clave) => _almacen.read(key: clave);

  @override
  Future<void> guardar(String clave, String valor) =>
      _almacen.write(key: clave, value: valor);

  @override
  Future<void> eliminar(String clave) => _almacen.delete(key: clave);
}
