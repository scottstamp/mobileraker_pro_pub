/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:common/data/dto/jrpc/rpc_response.dart';
import 'package:common/data/dto/pagination_result.dart';
import 'package:common/exceptions/mobileraker_exception.dart';
import 'package:common/network/jrpc_client_provider.dart';
import 'package:common/network/json_rpc_client.dart';
import 'package:common/service/moonraker/klippy_service.dart';
import 'package:common/util/extensions/ref_extension.dart';
import 'package:common/util/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../public_stub.dart';
import '../dto/create_filament.dart';
import '../dto/create_spool.dart';
import '../dto/create_vendor.dart';
import '../dto/get_extra_field.dart';
import '../dto/get_filament.dart';
import '../dto/get_spool.dart';
import '../dto/get_vendor.dart';
import '../dto/spool_group.dart';
import '../dto/spoolman_dto_mixin.dart';
import '../dto/spoolman_entity_type_enum.dart';
import '../dto/spoolman_filter.dart';
import '../dto/spoolman_search_result.dart';
import '../dto/spoolman_tag.dart';
import '../dto/update_filament.dart';
import '../dto/update_spool.dart';
import '../dto/update_vendor.dart';
import '../spoolman_server_info.dart';

part 'spoolman_service.g.dart';

@riverpod
SpoolmanService spoolmanService(Ref ref, String machineUUID) {
  final service = SpoolmanService(ref.watch(jrpcClientProvider(machineUUID)));
  ref.onDispose(service.dispose);
  return service;
}

/// The spool Moonraker books the used filament on, null if there is none.
///
/// Null as well while the machine is not connected, or if its Moonraker has no Spoolman.
@riverpod
class ActiveSpool extends _$ActiveSpool {
  /// Moonraker announces another active spool, but not the filament a print uses from it.
  static const refreshInterval = Duration(seconds: 30);

  @override
  Stream<GetSpool?> build(String machineUUID) async* {
    ref.keepAliveFor();

    final clientState = await ref.watch(jrpcClientStateProvider(machineUUID).future);
    if (!ref.mounted) return;
    if (clientState != ClientState.connected) {
      yield null;
      return;
    }

    final hasSpoolman = await ref.watch(
      klipperProvider(machineUUID).selectAsync((klipper) => klipper.hasSpoolmanComponent),
    );
    if (!ref.mounted) return;
    if (!hasSpoolman) {
      yield null;
      return;
    }

    final service = ref.watch(spoolmanServiceProvider(machineUUID));
    final controller = StreamController<GetSpool?>();
    ref.onDispose(controller.close);

    void emit(GetSpool? spool) {
      if (!controller.isClosed) controller.add(spool);
    }

    // Listen before the spool is fetched, so no change in between is missed
    final subscription = service.activeSpoolStream.listen(emit);
    ref.onDispose(subscription.cancel);

    emit(await service.getActiveSpool());
    if (!ref.mounted) return;

    final timer = Timer.periodic(refreshInterval, (_) async {
      try {
        emit(await service.getActiveSpool());
      } catch (e) {
        // The last known spool stays, the next refresh tries again
        talker.warning('[Spoolman $machineUUID] Could not refresh the active spool: $e');
      }
    });
    ref.onDispose(timer.cancel);

    yield* controller.stream;
  }
}

@Riverpod(retry: noRetry)
Future<SpoolmanServerInfo> spoolmanServerInfo(Ref ref, String machineUUID) =>
    ref.watch(spoolmanServiceProvider(machineUUID)).getServerInfo();

@riverpod
class SpoolmanCurrency extends _$SpoolmanCurrency {
  /// Spoolman's own default, used until its setting is known.
  static const fallback = 'EUR';

  @override
  String build(String machineUUID) {
    ref.keepAliveFor();
    _load(ref.watch(spoolmanServiceProvider(machineUUID)));
    return fallback;
  }

  Future<void> _load(SpoolmanService service) async {
    try {
      final currency = await service.getSystemCurrency();
      if (ref.mounted) state = currency;
    } catch (e) {
      talker.warning('[Spoolman $machineUUID] Could not read the currency: $e');
    }
  }
}

@riverpod
Future<PaginationResult<GetSpool>> spoolList(
  Ref ref,
  String machineUUID, {
  int? page,
  int? pageSize,
  SpoolmanFilter? filters,
}) =>
    ref.watch(spoolmanServiceProvider(machineUUID)).spoolList(pageSize: pageSize, page: page, filter: filters?.filters);

@riverpod
Future<PaginationResult<SpoolGroup>> spoolGroupList(
  Ref ref,
  String machineUUID,
  SpoolGroupBy groupBy, {
  int? page,
  int? pageSize,
  SpoolmanFilter? filters,
}) => ref
    .watch(spoolmanServiceProvider(machineUUID))
    .spoolGroups(groupBy, pageSize: pageSize, page: page, filter: filters?.filters);

@riverpod
Future<PaginationResult<GetFilament>> filamentList(
  Ref ref,
  String machineUUID, {
  int? page,
  int? pageSize,
  SpoolmanFilter? filters,
}) => ref
    .watch(spoolmanServiceProvider(machineUUID))
    .filamentList(pageSize: pageSize, page: page, filter: filters?.filters);

@riverpod
Future<PaginationResult<GetVendor>> vendorList(
  Ref ref,
  String machineUUID, {
  int? page,
  int? pageSize,
  SpoolmanFilter? filters,
}) => ref
    .watch(spoolmanServiceProvider(machineUUID))
    .vendorList(pageSize: pageSize, page: page, filter: filters?.filters);

@riverpod
Future<GetSpool?> spool(Ref ref, String machineUUID, int spoolID) =>
    ref.watch(spoolmanServiceProvider(machineUUID)).spool(spoolID);

@riverpod
Future<GetFilament?> filament(Ref ref, String machineUUID, int filamentID) =>
    ref.watch(spoolmanServiceProvider(machineUUID)).filament(filamentID);

@riverpod
Future<GetVendor?> vendor(Ref ref, String machineUUID, int vendorID) =>
    ref.watch(spoolmanServiceProvider(machineUUID)).vendor(vendorID);

@riverpod
Future<List<GetExtraField>> spoolmanExtraFields(Ref ref, String machineUUID, SpoolmanEntityType type) =>
    ref.watch(spoolmanServiceProvider(machineUUID)).getExtraFieldsFor(type);

/// A request Spoolman (or Moonraker on its behalf) turned down. [statusCode] is the HTTP status of Spoolman, null if
/// Moonraker could not reach it.
class SpoolmanException extends MobilerakerException {
  const SpoolmanException(super.message, {this.statusCode, super.parentException, super.parentStack});

  final int? statusCode;

  bool get isNotFound => statusCode == 404;

  /// E.g. an NFC tag that is already linked to something else
  bool get isConflict => statusCode == 409;
}

typedef _Response = ({Object? body, Map<String, dynamic> headers});

/// Spoolman (https://github.com/Donkie/Spoolman) the way Moonraker offers it.
///
/// The active spool is kept by Moonraker, which books the used filament on it. Everything else is a request to the
/// REST API of Spoolman (https://donkie.github.io/Spoolman/), sent through the proxy of Moonraker:
/// https://moonraker.readthedocs.io/en/latest/external_api/integrations/#spoolman
class SpoolmanService {
  SpoolmanService(this._client) {
    _client.addMethodListener(_onActiveSpoolSet, _activeSpoolSet);
  }

  static const _activeSpoolSet = 'notify_active_spool_set';

  final JsonRpcClient _client;
  final StreamController<GetSpool?> _activeSpoolController = StreamController.broadcast();

  /// The active spool whenever Moonraker announces another one, null for none.
  Stream<GetSpool?> get activeSpoolStream => _activeSpoolController.stream;

  void dispose() {
    _client.removeMethodListener(_onActiveSpoolSet, _activeSpoolSet);
    _activeSpoolController.close();
  }

  Future<void> _onActiveSpoolSet(Map<String, dynamic> notification) async {
    try {
      final params = (notification['params'] as List).first as Map;
      final spoolId = params['spool_id'] as int?;
      final active = spoolId == null ? null : await spool(spoolId);
      if (!_activeSpoolController.isClosed) _activeSpoolController.add(active);
    } catch (e, s) {
      talker.error('[Spoolman] Could not read the notification of the active spool', e, s);
    }
  }

  //////////////// Lists ////////////////

  /// The spools matching the [filter], which takes the query parameters of Spoolman's `GET /v1/spool` (`sort`,
  /// `allow_archived`, `filament.id`, ...). All of them without a [pageSize].
  Future<PaginationResult<GetSpool>> spoolList({int? pageSize, int? page, Map<String, dynamic>? filter}) =>
      _list('/spool', GetSpool.fromJson, pageSize: pageSize, page: page, filter: filter);

  /// The spools matching the [filter] grouped on one axis, with the aggregates of each group (Spoolman v0.26.0+).
  Future<PaginationResult<SpoolGroup>> spoolGroups(
    SpoolGroupBy groupBy, {
    int? pageSize,
    int? page,
    Map<String, dynamic>? filter,
  }) => _list(
    '/spool/group',
    SpoolGroup.fromJson,
    pageSize: pageSize,
    page: page,
    filter: {...?filter, 'group_by': groupBy.queryValue},
  );

  Future<PaginationResult<GetFilament>> filamentList({int? pageSize, int? page, Map<String, dynamic>? filter}) =>
      _list('/filament', GetFilament.fromJson, pageSize: pageSize, page: page, filter: filter);

  Future<PaginationResult<GetVendor>> vendorList({int? pageSize, int? page, Map<String, dynamic>? filter}) =>
      _list('/vendor', GetVendor.fromJson, pageSize: pageSize, page: page, filter: filter);

  /// Spools, filaments and manufacturers matching all words of the [query] (Spoolman v0.26.0+).
  Future<SpoolmanSearchResult> search(String query) async {
    final response = await _proxy('GET', '/search', query: {'q': query, 'limit': 50});
    return SpoolmanSearchResult.fromJson(_object(response.body));
  }

  /// The spool an NFC tag with the [uid] is linked to, archived ones as well (Spoolman v0.27.0+).
  Future<List<GetSpool>> spoolsByTag(String uid) async =>
      (await spoolList(filter: {'tag': uid, 'allow_archived': true})).items;

  /// The filament an NFC tag with the [uid] is linked to (Spoolman v0.27.0+).
  Future<List<GetFilament>> filamentsByTag(String uid) async => (await filamentList(filter: {'tag': uid})).items;

  /// Links the NFC tag with the [uid] to the [entity], a spool or a filament, so that the tag identifies it
  /// (Spoolman v0.27.0+). The [format] is a hint on the kind of tag, e.g. `ntag`.
  ///
  /// A tag belongs to one spool or filament: if it is linked to another one, this fails with a [SpoolmanException]
  /// that [SpoolmanException.isConflict]. Unlink it there first to move it.
  Future<SpoolmanTag> linkTag(SpoolmanIdentifiableDtoMixin entity, String uid, {String? format}) =>
      _send('POST', _tagPath(entity), {'uid': uid, 'format': ?format}, SpoolmanTag.fromJson);

  /// Takes the NFC tag with the [uid] off the [entity], a spool or a filament.
  Future<void> unlinkTag(SpoolmanIdentifiableDtoMixin entity, String uid) =>
      _proxy('DELETE', '${_tagPath(entity)}/$uid');

  static String _tagPath(SpoolmanIdentifiableDtoMixin entity) => switch (entity) {
    GetSpool() => '/spool/${entity.id}/tag',
    GetFilament() => '/filament/${entity.id}/tag',
    _ => throw ArgumentError.value(entity, 'entity', 'Only spools and filaments have tags'),
  };

  Future<List<String>> allMaterials() => _strings('/material');

  Future<List<String>> allLocations() => _strings('/location');

  //////////////// Single entities ////////////////

  /// Null if there is no spool with the [id].
  Future<GetSpool?> spool(int id) => _get('/spool/$id', GetSpool.fromJson);

  /// Null if there is no filament with the [id].
  Future<GetFilament?> filament(int id) => _get('/filament/$id', GetFilament.fromJson);

  /// Null if there is no manufacturer with the [id].
  Future<GetVendor?> vendor(int id) => _get('/vendor/$id', GetVendor.fromJson);

  //////////////// Active spool ////////////////

  Future<GetSpool?> getActiveSpool() async {
    final response = await _rpc('server.spoolman.get_spool_id');
    final spoolId = response.result['spool_id'] as int?;
    return spoolId == null ? null : spool(spoolId);
  }

  /// Makes Moonraker book the used filament on the [spool].
  Future<RpcResponse> setActiveSpool(GetSpool spool) =>
      _rpc('server.spoolman.post_spool_id', {'spool_id': spool.id});

  /// Makes Moonraker stop tracking the used filament.
  Future<RpcResponse> clearActiveSpool() => _rpc('server.spoolman.post_spool_id', {'spool_id': null});

  //////////////// Spool actions ////////////////

  Future<GetSpool> archiveSpool(GetSpool spool, [bool archive = true]) =>
      _send('PATCH', '/spool/${spool.id}', {'archived': archive}, GetSpool.fromJson);

  /// Books filament as used, either a [length] in mm or a [weight] in g. Negative values give filament back.
  Future<GetSpool> adjustFilamentOnSpool({required GetSpool spool, double? length, double? weight}) {
    assert((length == null) != (weight == null), 'Either a length or a weight');
    return _send('PUT', '/spool/${spool.id}/use', {'use_length': ?length, 'use_weight': ?weight}, GetSpool.fromJson);
  }

  /// Sets what is left on the [spool] from what it weighs with its filament, in g.
  Future<GetSpool> measureSpool({required GetSpool spool, required double grossWeight}) =>
      _send('PUT', '/spool/${spool.id}/measure', {'weight': grossWeight}, GetSpool.fromJson);

  //////////////// Create, update, delete ////////////////

  Future<GetSpool> createSpool(CreateSpool spool) => _send('POST', '/spool', spool.toJson(), GetSpool.fromJson);

  Future<GetFilament> createFilament(CreateFilament filament) =>
      _send('POST', '/filament', filament.toJson(), GetFilament.fromJson);

  Future<GetVendor> createVendor(CreateVendor vendor) =>
      _send('POST', '/vendor', vendor.toJson(), GetVendor.fromJson);

  Future<GetSpool> updateSpool(UpdateSpool spool) => _update('/spool', spool, GetSpool.fromJson);

  Future<GetFilament> updateFilament(UpdateFilament filament) => _update('/filament', filament, GetFilament.fromJson);

  Future<GetVendor> updateVendor(UpdateVendor vendor) => _update('/vendor', vendor, GetVendor.fromJson);

  /// Answers with the deleted [spool].
  Future<GetSpool> deleteSpool(GetSpool spool) => _delete('/spool', spool);

  /// Answers with the deleted [filament]. Spoolman refuses to delete a filament that still has spools.
  Future<GetFilament> deleteFilament(GetFilament filament) => _delete('/filament', filament);

  /// Answers with the deleted [vendor]. Spoolman refuses to delete a manufacturer that still has filaments.
  Future<GetVendor> deleteVendor(GetVendor vendor) => _delete('/vendor', vendor);

  //////////////// Server ////////////////

  Future<SpoolmanServerInfo> getServerInfo() async =>
      SpoolmanServerInfo.fromJson(_object((await _proxy('GET', '/info')).body));

  /// The currency of the prices, e.g. `EUR`.
  Future<String> getSystemCurrency() async {
    final setting = _object((await _proxy('GET', '/setting/currency')).body);
    // The values of settings are JSON themselves: "\"EUR\""
    return jsonDecode(setting['value'] as String) as String;
  }

  /// The custom fields of the entities of the [type], in the order set in Spoolman.
  Future<List<GetExtraField>> getExtraFieldsFor(SpoolmanEntityType type) async {
    final response = await _proxy('GET', '/field/${type.name}');
    return [for (final field in response.body as List) GetExtraField.fromJson(_object(field))]
      ..sort((a, b) => a.order.compareTo(b.order));
  }

  //////////////// Requests ////////////////

  Future<PaginationResult<T>> _list<T>(
    String path,
    T Function(Map<String, dynamic>) fromJson, {
    int? pageSize,
    int? page,
    Map<String, dynamic>? filter,
  }) async {
    final response = await _proxy(
      'GET',
      path,
      query: {...?filter, if (pageSize != null) ...{'limit': pageSize, 'offset': (page ?? 0) * pageSize}},
    );
    final items = [for (final item in response.body as List) fromJson(_object(item))];
    // Spoolman names the number of all matches next to the page of them
    final total = int.tryParse('${response.headers['x-total-count']}') ?? items.length;

    return PaginationResult(items, total, page ?? 0, pageSize ?? max(items.length, 1));
  }

  Future<List<String>> _strings(String path) async => [
    for (final value in (await _proxy('GET', path)).body as List) value as String,
  ];

  Future<T?> _get<T>(String path, T Function(Map<String, dynamic>) fromJson) async {
    try {
      return fromJson(_object((await _proxy('GET', path)).body));
    } on SpoolmanException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  Future<T> _send<T>(
    String method,
    String path,
    Map<String, dynamic> body,
    T Function(Map<String, dynamic>) fromJson,
  ) async => fromJson(_object((await _proxy(method, path, body: body)).body));

  Future<T> _update<T>(String path, SpoolmanUpdateDtoMixin update, T Function(Map<String, dynamic>) fromJson) =>
      _send('PATCH', '$path/${update.id}', update.toPatchJson(), fromJson);

  Future<T> _delete<T extends SpoolmanIdentifiableDtoMixin>(String path, T entity) async {
    await _proxy('DELETE', '$path/${entity.id}');
    return entity;
  }

  /// A request to the `/api/v1` of Spoolman. The [query] values are sent as Spoolman reads them: lists comma
  /// separated, null not at all.
  Future<_Response> _proxy(String method, String path, {Map<String, dynamic>? query, Map<String, dynamic>? body}) async {
    final queryParameters = {
      for (final MapEntry(:key, :value) in (query ?? const <String, dynamic>{}).entries)
        if (value != null) key: value is Iterable ? value.join(',') : '$value',
    };

    final result = (await _rpc('server.spoolman.proxy', {
      'request_method': method,
      'path': '/v1$path',
      if (queryParameters.isNotEmpty) 'query': Uri(queryParameters: queryParameters).query,
      'body': ?body,
      // Answers with the error of Spoolman instead of failing the whole request
      'use_v2_response': true,
    })).result;

    if (result['error'] case final Map error) {
      final statusCode = error['status_code'];
      throw SpoolmanException(
        'Spoolman request $method $path failed: ${error['message']}',
        statusCode: statusCode is int ? statusCode : int.tryParse('$statusCode'),
      );
    }

    return (
      body: result['response'],
      headers: {
        // The names of HTTP headers are case-insensitive
        for (final MapEntry(:key, :value) in (result['response_headers'] as Map? ?? const {}).entries)
          '$key'.toLowerCase(): value,
      },
    );
  }

  Future<RpcResponse> _rpc(String method, [Map<String, dynamic>? params]) async {
    try {
      return await _client.sendJRpcMethod(method, params: params);
    } on JRpcError catch (e, s) {
      throw SpoolmanException('Spoolman request $method failed: ${e.message}', parentException: e, parentStack: s);
    }
  }

  static Map<String, dynamic> _object(Object? json) => (json as Map).cast<String, dynamic>();
}
