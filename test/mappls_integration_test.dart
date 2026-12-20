import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mappls_gl/mappls_gl.dart';
import 'package:family_location_tracker/core/config/app_config.dart';
import 'package:family_location_tracker/core/services/app_update_service.dart';
import 'package:family_location_tracker/features/geofence/domain/models/safe_place_model.dart';
import 'package:family_location_tracker/features/geofence/services/safe_places_service.dart';
import 'package:family_location_tracker/features/map/data/geo_geometry_helper.dart';
import 'package:family_location_tracker/features/map/data/mappls_service.dart';
import 'package:family_location_tracker/features/map/domain/models/member_map_state.dart';
import 'package:family_location_tracker/features/tracking/services/virtual_location_service.dart';

void main() {
  group('AppConfig & Mappls Baseline', () {
    test('default compile-time config uses Nearo v1.95 with zero deleted credentials', () {
      expect(AppConfig.supabaseUrl, isEmpty);
      expect(AppConfig.supabaseAnonKey, isEmpty);
      expect(AppConfig.hasSupabaseConfig, isFalse);
      expect(AppConfig.isFullyConfigured, isFalse);
      expect(AppConfig.appName, equals('Nearo'));
      expect(AppConfig.appVersion, equals('1.95'));
      expect(AppConfig.appBuildNumber, equals(15));
      expect(AppConfig.maxFamilyMembers, equals(7));
    });

    test('AppReleaseInfo compares build numbers cleanly', () {
      final patch = AppReleaseInfo.fromJson({
        'version': '1.96',
        'build_number': 16,
        'apk_url': 'https://example.com/nearo.apk',
        'release_notes': 'Bug fixes',
        'is_mandatory': false,
      });
      expect(patch.isNewerThan(15), isTrue);
      expect(patch.isNewerThan(16), isFalse);
      expect(patch.isNewerThan(17), isFalse);
    });

    test('VirtualLocationService validates Easter-egg promo code case-insensitively', () {
      expect(VirtualLocationService.isValidPromoCode('NEARO-GHOST'), isTrue);
      expect(VirtualLocationService.isValidPromoCode('  nearo ghost  '), isTrue);
      expect(VirtualLocationService.isValidPromoCode('WRONG-CODE'), isFalse);
      expect(VirtualLocationService.isValidPromoCode(''), isFalse);
    });

    test('AppMapStyleMode exposes only Dark and Light modes', () {
      expect(AppMapStyleMode.values.map((m) => m.label).toList(),
          equals(['Dark', 'Light']));
    });
  });

  group('SafePlace Haversine Preservation & Polygon Ring Geometry', () {
    final home = SafePlaceModel(
      id: 'sp-1',
      familyId: 'fam-1',
      name: 'Home (Mumbai)',
      icon: 'home',
      latitude: 19.0760,
      longitude: 72.8777,
      radiusMeters: 200.0,
      createdAt: DateTime.utc(2026, 12, 1),
    );

    test('preserves exact Haversine distance & containment check', () {
      expect(home.contains(19.0770, 72.8777), isTrue);
      expect(home.contains(19.0860, 72.8777), isFalse);

      final found = SafePlacesService.findEnclosingPlace(
        [home],
        19.0768,
        72.8777,
      );
      expect(found?.name, equals('Home (Mumbai)'));
    });

    test('generates closed meter-accurate circular polygon rings', () {
      final ring = GeoGeometryHelper.circlePolygonRing(
        centerLat: 19.0760,
        centerLon: 72.8777,
        radiusMeters: 300.0,
        steps: 36,
      );

      expect(ring.length, equals(37));
      expect(ring.first, equals(ring.last));

      final dist = GeoGeometryHelper.haversineDistanceMeters(
        lat1: 19.0760,
        lon1: 72.8777,
        lat2: ring[0].lat,
        lon2: ring[0].lon,
      );
      expect(dist, closeTo(300.0, 2.5));
    });
  });

  group('MapplsService Search, PlaceDetail Resolution, Polyline6 & ReverseGeocode', () {
    test('suggests all similar places including mapplsPin-only results and resolves on selection', () async {
      var detailCalls = 0;
      final service = MapplsService(
        autoSuggestFn: (query, _) async => AutoSuggestResponse.fromMap({
          'suggestedLocations': [
            {
              'placeName': 'Moti Fuel Centre',
              'placeAddress': 'Pundag Road, Ranchi',
              'mapplsPin': 'pin001',
              'type': 'POI',
            },
            {
              'placeName': 'Moti Nagar Market',
              'placeAddress': 'Ranchi, Jharkhand',
              'mapplsPin': 'pin002',
              'latitude': 23.352,
              'longitude': 85.288,
            },
          ],
          'suggestedSearches': [
            {
              'keyword': 'Moti Mahal',
              'identifier': 'Restaurant',
              'location': 'Main Road, Ranchi',
              'mapplsPin': 'pin003',
            },
          ],
        }),
        textSearchFn: (query, _) async => AutoSuggestResponse.fromMap({
          'suggestedLocations': [
            {
              'placeName': 'Moti Fuel Centre',
              'placeAddress': 'Pundag Road, Ranchi',
              'mapplsPin': 'pin001',
            },
            {
              'placeName': 'Moti Bakery',
              'placeAddress': 'Argora, Ranchi',
              'mapplsPin': 'pin004',
            },
          ],
        }),
        placeDetailFn: (pin) async {
          detailCalls++;
          return PlaceDetailResponse.fromMap({
            'mapplsPin': pin,
            'placeName': 'Moti Fuel Centre',
            'address': 'Pundag Road, Ranchi, Jharkhand',
            'latitude': 23.3501,
            'longitude': 85.2869,
          });
        },
        httpClient: MockClient((_) async => http.Response('[]', 200)),
      );

      final suggestions = await service.searchPlaces('Moti');
      expect(suggestions.length, equals(4));
      expect(suggestions.map((e) => e.title), containsAll([
        'Moti Fuel Centre',
        'Moti Nagar Market',
        'Moti Bakery',
        'Moti Mahal',
      ]));
      expect(suggestions.first.hasCoordinates, isFalse);

      final resolved = await service.resolvePlaceCoordinates(suggestions.first);
      expect(detailCalls, equals(1));
      expect(resolved.hasCoordinates, isTrue);
      expect(resolved.lat, closeTo(23.3501, 0.0001));
      expect(resolved.lon, closeTo(85.2869, 0.0001));
    });

    test('caches reverse geocode within 60m and clears caches cleanly', () async {
      var revCalls = 0;
      final service = MapplsService(
        reverseGeocodeFn: (lat, lon) async {
          revCalls++;
          return ReverseGeocodeResponse.fromMap({
            'results': [
              {
                'poi': 'Moti Fuel Centre',
                'street': 'Pundag Road',
                'city': 'Ranchi',
                'formatted_address': 'Moti Fuel Centre, Pundag Road, Ranchi',
              },
            ],
          });
        },
      );

      final first = await service.reverseGeocode(
        lat: 23.3500,
        lon: 85.2870,
        memberCacheKey: 'u-1',
      );
      expect(first?.title, equals('Moti Fuel Centre'));
      expect(revCalls, equals(1));

      final second = await service.reverseGeocode(
        lat: 23.3501,
        lon: 85.2870,
        memberCacheKey: 'u-1',
      );
      expect(second?.formatted, equals(first?.formatted));
      expect(revCalls, equals(1));

      service.clearCaches();
      expect(service.getCachedAddressForMember('u-1'), isNull);
    });

    test('decodes polyline6 direction geometry accurately', () async {
      // Sample polyline6 points near Ranchi: (23.350000, 85.287000) -> (23.355000, 85.290000)
      String encodePolyline6(List<List<double>> coords) {
        final buf = StringBuffer();
        int prevLat = 0;
        int prevLng = 0;
        void writeVal(int v) {
          var val = v < 0 ? ~(v << 1) : (v << 1);
          while (val >= 0x20) {
            buf.writeCharCode((0x20 | (val & 0x1f)) + 63);
            val >>= 5;
          }
          buf.writeCharCode(val + 63);
        }

        for (final pt in coords) {
          final lat = (pt[0] * 1e6).round();
          final lng = (pt[1] * 1e6).round();
          writeVal(lat - prevLat);
          writeVal(lng - prevLng);
          prevLat = lat;
          prevLng = lng;
        }
        return buf.toString();
      }

      final encoded = encodePolyline6([
        [23.350000, 85.287000],
        [23.352500, 85.288500],
        [23.355000, 85.290000],
      ]);

      final service = MapplsService(
        directionFn: (sLat, sLon, eLat, eLon, profile) async {
          expect(profile, equals(DirectionCriteria.PROFILE_WALKING));
          return DirectionResponse(
            code: 'Ok',
            routes: [
              DirectionsRoute(
                distance: 840.0,
                duration: 540.0,
                geometry: encoded,
              ),
            ],
          );
        },
      );

      final route = await service.calculateRoute(
        startLat: 23.35,
        startLon: 85.287,
        endLat: 23.355,
        endLon: 85.29,
        mode: MapplsRouteMode.fromMotionMode('Walking'),
      );

      expect(route.points.length, equals(3));
      expect(route.points.first.lat, closeTo(23.35, 0.0001));
      expect(route.points.last.lon, closeTo(85.29, 0.0001));
      expect(route.formattedDistance, equals('840 m'));
      expect(route.formattedDuration, equals('9 min'));
    });

    test('MemberMapState preserves motion thresholds and safe-zone priority', () {
      const walking = MemberMapState(
        userId: 'u1',
        name: 'Sarah',
        phoneModel: 'Pixel 8',
        role: 'member',
        statusLabel: 'Out',
        lat: 19.0760,
        lng: 72.8777,
        speed: 1.5,
        safePlaceName: 'Home',
        resolvedAddress: '200 Broad St',
      );
      expect(walking.motionMode, equals('Walking'));
      expect(walking.motionIcon, equals('🚶'));
      expect(walking.locationSummary, equals('Inside Safe Zone: Home'));
    });

    test('falls back cleanly to Photon search & OSRM route when Mappls REST is unavailable', () async {
      final mockHttp = MockClient((req) async {
        if (req.url.host == 'photon.komoot.io') {
          return http.Response(
            jsonEncode({
              'features': [
                {
                  'geometry': {
                    'coordinates': [85.287, 23.350],
                  },
                  'properties': {
                    'name': 'Moti Fuel Centre',
                    'street': 'Pundag Road',
                    'city': 'Ranchi',
                    'osm_value': 'fuel',
                  },
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'router.project-osrm.org') {
          // 2-point polyline5 (~23.35, 85.28 -> ~23.36, 85.29)
          return http.Response(
            jsonEncode({
              'routes': [
                {
                  'distance': 1420.0,
                  'duration': 210.0,
                  'geometry': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = MapplsService(
        autoSuggestFn: (_, __) => throw Exception('Mappls scope disabled'),
        textSearchFn: (_, __) => throw Exception('Mappls scope disabled'),
        directionFn: (_, __, ___, ____, _____) =>
            throw Exception('Mappls scope disabled'),
        httpClient: mockHttp,
      );

      final places = await service.searchPlaces('Moti Fuel');
      expect(places, isNotEmpty);
      expect(places.first.title, equals('Moti Fuel Centre'));
      expect(places.first.hasCoordinates, isTrue);

      final route = await service.calculateRoute(
        startLat: 23.35,
        startLon: 85.28,
        endLat: 23.36,
        endLon: 85.29,
      );
      expect(route.points.length, greaterThanOrEqualTo(2));
      expect(route.distanceMeters, equals(1420.0));
      service.dispose();
    });

    test('ranks nearby matching places ahead of faraway matches and formats distanceLabel', () async {
      final service = MapplsService(
        autoSuggestFn: (_, __) async => AutoSuggestResponse.fromMap({
          'suggestedLocations': [
            {
              'placeName': 'Moti Fuel Station Delhi',
              'placeAddress': 'New Delhi',
              'mapplsPin': 'far001',
              'latitude': 28.6139,
              'longitude': 77.2090,
            },
            {
              'placeName': 'Moti Petrol Pump',
              'placeAddress': 'Pundag, Ranchi',
              'mapplsPin': 'near001',
              'latitude': 23.3525,
              'longitude': 85.2885,
            },
          ],
        }),
        textSearchFn: (_, __) async => AutoSuggestResponse(),
        httpClient: MockClient((_) async => http.Response('[]', 200)),
      );

      final ranked = await service.searchPlaces(
        'Moti',
        biasLat: 23.35112,
        biasLon: 85.28799,
      );
      expect(ranked.length, greaterThanOrEqualTo(2));
      expect(ranked.first.placeId, equals('near001'));
      expect(ranked.first.distanceLabel, contains('m away'));
      expect(ranked.last.placeId, equals('far001'));
      expect(ranked.last.distanceLabel, contains('km away'));
      service.dispose();
    });
  });
}
