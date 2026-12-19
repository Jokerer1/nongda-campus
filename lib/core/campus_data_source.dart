import 'package:nongda_core/nongda_core.dart';

/// 控制器依赖的取数入口：生产环境走 [CampusApi]，测试可注入替身。
abstract interface class CampusDataSource {
  Future<TimetableFetchResult> fetchTimetable({
    void Function(String message)? onProgress,
  });

  Future<CampusCardInfo> fetchCardInfo({bool forceRefresh = false});

  Future<List<SavedElectricityRoom?>> fetchSavedElectricityRooms({
    int maxSlots = 2,
  });

  Future<ElectricityBalance> fetchElectricityBalance({
    required String areaName,
    required String buildingName,
    required String roomId,
    required String mertype,
    int? slot,
  });

  Future<ElectricityBalance?> fetchSavedElectricityBalance({int slot = 0});
}

/// 默认实现：把取数原样转发给 [CampusApi]。
class ApiCampusDataSource implements CampusDataSource {
  ApiCampusDataSource(this._api);

  final CampusApi _api;

  @override
  Future<TimetableFetchResult> fetchTimetable({
    void Function(String message)? onProgress,
  }) =>
      _api.timetable.fetchSemesterTimetable(onProgress: onProgress);

  @override
  Future<CampusCardInfo> fetchCardInfo({bool forceRefresh = false}) =>
      _api.campusCard.fetchRechargeInfo(forceRefresh: forceRefresh);

  @override
  Future<List<SavedElectricityRoom?>> fetchSavedElectricityRooms({
    int maxSlots = 2,
  }) =>
      _api.electricity.getSavedRooms(maxSlots: maxSlots);

  @override
  Future<ElectricityBalance> fetchElectricityBalance({
    required String areaName,
    required String buildingName,
    required String roomId,
    required String mertype,
    int? slot,
  }) =>
      _api.electricity.getBalance(
        areaName: areaName,
        buildingName: buildingName,
        roomId: roomId,
        mertype: mertype,
        slot: slot,
      );

  @override
  Future<ElectricityBalance?> fetchSavedElectricityBalance({int slot = 0}) =>
      _api.electricity.getSavedBalance(slot: slot);
}
