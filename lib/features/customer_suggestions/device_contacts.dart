import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'customer_directory.dart';

/// Reads names and numbers from the tablet's contacts. Nothing is written to
/// contacts and nothing leaves the device.
class DeviceContacts {
  const DeviceContacts();

  static const MethodChannel _channel =
      MethodChannel('com.example.receipt_generator/contacts');

  /// Asks the device user for permission when [ask] is true and it has not
  /// been given yet. Returns whether it is allowed now.
  Future<bool> allowed({bool ask = false}) async {
    try {
      var status = await Permission.contacts.status;
      if (!status.isGranted && ask) {
        status = await Permission.contacts.request();
        // Android stops showing the dialog after repeated refusals.
        if (status.isPermanentlyDenied) await openAppSettings();
      }
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<List<RawCustomer>> read() async {
    try {
      final rows = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'getPhoneContacts',
      );
      return [
        for (final row in rows ?? const <Map<Object?, Object?>>[])
          (
            name: (row['name'] as String?) ?? '',
            phone: (row['number'] as String?) ?? '',
          ),
      ];
    } catch (_) {
      return const [];
    }
  }
}
