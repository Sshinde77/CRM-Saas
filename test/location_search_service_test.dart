import 'package:crm_saas/services/location_search_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const channel = MethodChannel('crm_saas/geocoder');
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  void deviceReturns(List<Map<String, String?>> rows) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => rows,
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  Map<String, String?> row(String line) => {
    'line': line,
    'locality': 'Hyderabad',
    'adminArea': 'Telangana',
    'postalCode': '500085',
    'country': 'India',
  };

  test('uses the Google address and splits off city and pincode', () async {
    deviceReturns([
      row(
        'Plot number 35, Bhagyanagar Colony, Madhapur, Hyderabad, '
        'Telangana 500085, India',
      ),
    ]);
    final result = await const LocationSearchService().reverseLookup(
      const LatLng(17.1, 78.1),
    );
    expect(result?.displayName, startsWith('Plot number 35'));
    expect(
      result?.addressLine,
      'Plot number 35, Bhagyanagar Colony, Madhapur',
    );
    expect(result?.city, 'Hyderabad');
    expect(result?.postcode, '500085');
    expect(result?.location, const LatLng(17.1, 78.1));
  });

  test('prefers a street address over a plus code', () async {
    deviceReturns([
      row('P97X+2GP, Borabanda, Hyderabad, Telangana 500085, India'),
      row('Sri Vivekananda Nagar, Hyderabad, Telangana 500085, India'),
    ]);
    final result = await const LocationSearchService().reverseLookup(
      const LatLng(17.2, 78.2),
    );
    expect(result?.addressLine, 'Sri Vivekananda Nagar');
  });

  test('drops the plus code when it is the only answer', () async {
    deviceReturns([
      row('P97X+2GP, Borabanda, Hyderabad, Telangana 500085, India'),
    ]);
    final result = await const LocationSearchService().reverseLookup(
      const LatLng(17.3, 78.3),
    );
    expect(result?.addressLine, 'Borabanda');
  });
}
